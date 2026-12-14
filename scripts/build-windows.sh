#!/usr/bin/env bash
#
# Build ffmpeg.exe + ffprobe.exe for Windows x64 using MSYS2/MinGW64.
#
# Run inside an MSYS2 MINGW64 shell (the GitHub Actions msys2/setup-msys2
# action provides this). The exes link the third-party libraries as DLLs
# from MSYS2; those DLLs go next to them in the package, where Windows looks
# first, so it needs nothing beyond Windows' own DLLs.
#
# Usage:
#   FFMPEG_VERSION=9.1 BUILD_COMMIT=abc123 ./scripts/build-windows.sh
#
# Outputs:
#   dist/ffmpeg-${FFMPEG_VERSION}-windows-x64.zip: ffmpeg.exe, ffprobe.exe, the MSYS2
#   DLLs they load, COPYING.GPLv3, SOURCE.txt

set -euo pipefail

: "${FFMPEG_VERSION:?FFMPEG_VERSION required (e.g. 9.1)}"
: "${BUILD_COMMIT:=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}"
: "${BUILD_DATE:=$(date -u +'%Y-%m-%dT%H:%M:%SZ')}"
: "${JOBS:=$(nproc 2>/dev/null || echo 4)}"

ARCH=x64
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${REPO_ROOT}/.work-windows-${ARCH}"
DIST="${REPO_ROOT}/dist"
PKG_NAME="ffmpeg-${FFMPEG_VERSION}-windows-${ARCH}"

mkdir -p "$WORK" "$DIST/${PKG_NAME}"

# ---------------------------------------------------------------------------
# 1. Verify build environment
# ---------------------------------------------------------------------------
if [ "${MSYSTEM:-}" != "MINGW64" ] && [ "${MSYSTEM:-}" != "UCRT64" ]; then
  echo "build-windows: must run inside MSYS2 MINGW64/UCRT64 shell" >&2
  exit 1
fi

PACMAN_TOOLS=(
  base-devel
  mingw-w64-x86_64-toolchain
  mingw-w64-x86_64-pkgconf
  mingw-w64-x86_64-nasm
  mingw-w64-x86_64-cmake
)
# Libraries ffmpeg is built against; SOURCE.txt lists them.
PACMAN_LIBS=(
  mingw-w64-x86_64-x264
  mingw-w64-x86_64-x265
  mingw-w64-x86_64-libvpx
  mingw-w64-x86_64-lame
  mingw-w64-x86_64-opus
  mingw-w64-x86_64-libvorbis
  mingw-w64-x86_64-srt
  mingw-w64-x86_64-freetype
  mingw-w64-x86_64-harfbuzz
  mingw-w64-x86_64-openssl
  mingw-w64-x86_64-dav1d
  mingw-w64-x86_64-aom
  mingw-w64-x86_64-libxml2
  mingw-w64-x86_64-amf-headers
)

echo "==> Installing MSYS2 packages"
pacman -S --needed --noconfirm "${PACMAN_TOOLS[@]}" "${PACMAN_LIBS[@]}"

# ---------------------------------------------------------------------------
# 2. Download ffmpeg source and apply patches
# ---------------------------------------------------------------------------
SRC_TAR="${WORK}/ffmpeg-${FFMPEG_VERSION}.tar.gz"
SRC_DIR="${WORK}/ffmpeg-${FFMPEG_VERSION}"

if [ ! -f "$SRC_TAR" ]; then
  echo "==> Downloading ffmpeg ${FFMPEG_VERSION}"
  curl -fsSL "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.gz" -o "$SRC_TAR"
fi

if [ ! -d "$SRC_DIR" ]; then
  echo "==> Extracting"
  tar -xz -C "$WORK" -f "$SRC_TAR"

  echo "==> Applying patches"
  while read -r p; do
    patch -d "$SRC_DIR" -p1 < "${REPO_ROOT}/contrib/$p"
  done < "${REPO_ROOT}/contrib/series"
fi

# ---------------------------------------------------------------------------
# 3. Configure & build
# ---------------------------------------------------------------------------
echo "==> Configuring"

cd "$SRC_DIR"

./configure \
  --prefix="${WORK}/install" \
  --extra-version="flumixa-${BUILD_COMMIT}-${BUILD_DATE}" \
  --pkg-config-flags="--static" \
  --extra-cflags="-O2" \
  --extra-libs="-lpthread -lm -lz -lws2_32 -lcrypt32" \
  --enable-static \
  --disable-shared \
  --enable-gpl \
  --enable-version3 \
  --enable-openssl \
  --enable-libxml2 \
  --enable-libfreetype \
  --enable-libharfbuzz \
  --enable-libsrt \
  --enable-libx264 \
  --enable-libx265 \
  --enable-libvpx \
  --enable-libmp3lame \
  --enable-libopus \
  --enable-libvorbis \
  --enable-libdav1d \
  --enable-libaom \
  --enable-d3d11va \
  --enable-dxva2 \
  --enable-mediafoundation \
  --enable-amf \
  --disable-indev=vfwcap \
  --disable-ffplay \
  --disable-libcurl \
  --disable-doc \
  --disable-debug

echo "==> Building (-j${JOBS})"
make -j"${JOBS}"

# ---------------------------------------------------------------------------
# 4. Package
# ---------------------------------------------------------------------------
echo "==> Linkage report"
ldd ./ffmpeg.exe ./ffprobe.exe
# Video for Windows (AVICAP32, MSVFW32) isn't on Windows Server without the
# Desktop Experience, and an exe importing it doesn't start there
# (0xC0000135). Only the vfwcap capture device needs it, disabled above.
if ldd ./ffmpeg.exe ./ffprobe.exe | grep -Ei '^[[:space:]]*(avicap32|msvfw32)\.dll'; then
  echo "build-windows: the exes import Video for Windows (above)" >&2
  exit 1
fi

echo "==> Packaging"
# ffprobe.exe is built alongside ffmpeg.exe by the same `make` invocation
# (configure leaves it enabled by default). Both go into the package — the
# Wails desktop app uses ffprobe for media metadata extraction.
strip ffmpeg.exe ffprobe.exe
PKG="${DIST}/${PKG_NAME}"
rm -f "$PKG"/*.dll
cp ffmpeg.exe ffprobe.exe "$PKG/"

# The MSYS2 DLLs the exes load, their dependencies included (ldd lists the
# whole tree), go next to them: the linker takes a library's DLL import
# library over its static archive, and a user's machine has no MSYS2.
# Windows' own DLLs stay the system's.
BUNDLED=()
while read -r name path; do
  cp "$path" "$PKG/$name"
  BUNDLED+=("$path")
done < <(ldd ./ffmpeg.exe ./ffprobe.exe | awk '$2 == "=>" && $3 ~ /^\/mingw64\// {print $1, $3}' | sort -u)
echo "    bundled ${#BUNDLED[@]} DLLs"

echo "==> Linkage of the package"
ldd "$PKG/ffmpeg.exe" "$PKG/ffprobe.exe"
# Windows looks in the exe's folder first, so a bundled DLL resolves there;
# one still resolving to MSYS2 (or not at all) is missing on a user's machine.
if ldd "$PKG/ffmpeg.exe" "$PKG/ffprobe.exe" | grep -E '=> /(mingw64|usr)/|\?\?\?|not found'; then
  echo "build-windows: the package needs DLLs it doesn't carry (above)" >&2
  exit 1
fi

"$PKG/ffmpeg.exe"  -version > "$PKG/ffmpeg.version.txt"  2>&1 || true
"$PKG/ffprobe.exe" -version > "$PKG/ffprobe.version.txt" 2>&1 || true

# The packages the bundled DLLs come from.
mapfile -t RUNTIME_PKGS < <(pacman -Qqo "${BUNDLED[@]}" | sort -u)

# Licence and where to get the corresponding source (GPL version 3).
cp "${SRC_DIR}/COPYING.GPLv3" "$PKG/"
{
  echo "MSYS2 MINGW64 packages ffmpeg is built against, and those whose DLLs are"
  echo "bundled next to the exes"
  echo "(sources: https://packages.msys2.org, recipes: https://github.com/msys2/MINGW-packages):"
  pacman -Q "${PACMAN_LIBS[@]}" "${RUNTIME_PKGS[@]}" | sort -u
} | sh "${REPO_ROOT}/scripts/source-info.sh" "$PKG/SOURCE.txt"

sh "${REPO_ROOT}/scripts/check-build.sh" "$PKG/ffmpeg.exe"

( cd "$DIST" && \
  if command -v zip >/dev/null 2>&1; then
    zip -r "${PKG_NAME}.zip" "${PKG_NAME}"
  else
    7z a -tzip "${PKG_NAME}.zip" "${PKG_NAME}"
  fi )

ls -lh "${DIST}/${PKG_NAME}.zip"
echo "==> Done: ${DIST}/${PKG_NAME}.zip"
