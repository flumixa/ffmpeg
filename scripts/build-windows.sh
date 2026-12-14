#!/usr/bin/env bash
#
# Build a static ffmpeg.exe for Windows x64 using MSYS2/MinGW64.
#
# Run inside an MSYS2 MINGW64 shell (the GitHub Actions msys2/setup-msys2
# action provides this). All third-party libraries are statically linked;
# the resulting .exe depends only on KERNEL32/USER32/etc. (Windows system DLLs).
#
# Usage:
#   FFMPEG_VERSION=8.0.1 BUILD_COMMIT=abc123 ./scripts/build-windows.sh
#
# Outputs:
#   dist/ffmpeg-${FFMPEG_VERSION}-windows-x64.zip: ffmpeg.exe, ffprobe.exe, COPYING.GPLv3, SOURCE.txt

set -euo pipefail

: "${FFMPEG_VERSION:?FFMPEG_VERSION required (e.g. 8.0.1)}"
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
# Static deps from MSYS2/MinGW64 repos. MSYS2 ships static (.a) variants of
# all these libraries via the same package. SOURCE.txt lists them.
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

# `-static`: MSYS2 packages ship each library as libfoo.a and as the DLL
# import library libfoo.dll.a, and without it the linker takes the DLL's.
# The exe then needs DLLs that only MSYS2 has (it runs inside MSYS2, fails
# with 0xC0000135 anywhere else). --pkg-config-flags=--static adds the
# libraries' own dependencies to the link.
./configure \
  --prefix="${WORK}/install" \
  --extra-version="flumixa-${BUILD_COMMIT}-${BUILD_DATE}" \
  --pkg-config-flags="--static" \
  --extra-cflags="-O2" \
  --extra-ldflags="-static" \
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
  --disable-ffplay \
  --disable-doc \
  --disable-debug

echo "==> Building (-j${JOBS})"
make -j"${JOBS}"

# ---------------------------------------------------------------------------
# 4. Package
# ---------------------------------------------------------------------------
echo "==> Linkage report"
ldd ./ffmpeg.exe ./ffprobe.exe
# Only Windows' own DLLs may remain: anything MSYS2 provides (/mingw64,
# /usr/bin) or that isn't found is missing on a user's machine.
if ldd ./ffmpeg.exe ./ffprobe.exe | grep -Ei '=> /(mingw64|usr)/|not found'; then
  echo "build-windows: the exes need DLLs that only MSYS2 provides (above)" >&2
  exit 1
fi

echo "==> Packaging"
# ffprobe.exe is built alongside ffmpeg.exe by the same `make` invocation
# (configure leaves it enabled by default). Both go into the package — the
# Wails desktop app uses ffprobe for media metadata extraction.
strip ffmpeg.exe ffprobe.exe
cp ffmpeg.exe ffprobe.exe "${DIST}/${PKG_NAME}/"

"${DIST}/${PKG_NAME}/ffmpeg.exe"  -version > "${DIST}/${PKG_NAME}/ffmpeg.version.txt"  2>&1 || true
"${DIST}/${PKG_NAME}/ffprobe.exe" -version > "${DIST}/${PKG_NAME}/ffprobe.version.txt" 2>&1 || true

# Licence and where to get the corresponding source (GPL version 3).
cp "${SRC_DIR}/COPYING.GPLv3" "${DIST}/${PKG_NAME}/"
{
  echo "MSYS2 MINGW64 packages and their dependencies, linked statically"
  echo "(sources: https://packages.msys2.org, recipes: https://github.com/msys2/MINGW-packages):"
  pacman -Q "${PACMAN_LIBS[@]}"
} | sh "${REPO_ROOT}/scripts/source-info.sh" "${DIST}/${PKG_NAME}/SOURCE.txt"

sh "${REPO_ROOT}/scripts/check-build.sh" "${DIST}/${PKG_NAME}/ffmpeg.exe"

( cd "$DIST" && \
  if command -v zip >/dev/null 2>&1; then
    zip -r "${PKG_NAME}.zip" "${PKG_NAME}"
  else
    7z a -tzip "${PKG_NAME}.zip" "${PKG_NAME}"
  fi )

ls -lh "${DIST}/${PKG_NAME}.zip"
echo "==> Done: ${DIST}/${PKG_NAME}.zip"
