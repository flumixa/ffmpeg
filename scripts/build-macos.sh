#!/usr/bin/env bash
#
# Build a static-ish ffmpeg binary for macOS with the same codec set and
# patches as the Linux Alpine build (GPL version 3: x264, x265, vpx,
# dav1d, aom, mp3lame, opus, vorbis, srt, freetype) plus VideoToolbox HW
# acceleration native to macOS.
#
# Apple does not allow fully static binaries (libSystem cannot be statically
# linked), so the resulting binary is statically linked against all third-party
# libraries but dynamically linked against macOS system libraries. This is the
# same approach used by evermeet.cx and BtbN macOS builds.
#
# Usage:
#   FFMPEG_VERSION=9.1 ARCH=arm64 BUILD_COMMIT=abc123 ./scripts/build-macos.sh
#
# Outputs:
#   dist/ffmpeg-${FFMPEG_VERSION}-darwin-${ARCH}.tar.gz
#   dist/ffmpeg-${FFMPEG_VERSION}-darwin-${ARCH}/ffmpeg
#   dist/ffmpeg-${FFMPEG_VERSION}-darwin-${ARCH}/ffprobe
#   dist/ffmpeg-${FFMPEG_VERSION}-darwin-${ARCH}/COPYING.GPLv3, SOURCE.txt

set -euo pipefail

: "${FFMPEG_VERSION:?FFMPEG_VERSION required (e.g. 9.1)}"
: "${ARCH:=$(uname -m)}"
: "${BUILD_COMMIT:=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}"
: "${BUILD_DATE:=$(date -u +'%Y-%m-%dT%H:%M:%SZ')}"
: "${JOBS:=$(sysctl -n hw.ncpu)}"

case "$ARCH" in
  arm64|aarch64) ARCH=arm64 ;;
  x86_64|amd64)  ARCH=x86_64 ;;
  *) echo "build-macos: unsupported arch '$ARCH'" >&2; exit 1 ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${REPO_ROOT}/.work-macos-${ARCH}"
DIST="${REPO_ROOT}/dist"
PKG_NAME="ffmpeg-${FFMPEG_VERSION}-darwin-${ARCH}"

mkdir -p "$WORK" "$DIST/${PKG_NAME}"

# ---------------------------------------------------------------------------
# 1. Install build dependencies via Homebrew (idempotent)
# ---------------------------------------------------------------------------
echo "==> Installing Homebrew dependencies"

BREW_TOOLS=(pkg-config nasm yasm cmake automake libtool autoconf gettext)
# Libraries ffmpeg links against; SOURCE.txt lists them with their dependencies.
BREW_LIBS=(
  x264 x265 libvpx lame opus libvorbis
  srt freetype openssl@3 dav1d aom libxml2 harfbuzz
)

for pkg in "${BREW_TOOLS[@]}" "${BREW_LIBS[@]}"; do
  brew list --formula "$pkg" >/dev/null 2>&1 || brew install "$pkg"
done

BREW_PREFIX="$(brew --prefix)"
PKG_CONFIG_PATH="${BREW_PREFIX}/lib/pkgconfig"
PKG_CONFIG_PATH="${PKG_CONFIG_PATH}:${BREW_PREFIX}/opt/openssl@3/lib/pkgconfig"
PKG_CONFIG_PATH="${PKG_CONFIG_PATH}:${BREW_PREFIX}/opt/libxml2/lib/pkgconfig"
export PKG_CONFIG_PATH

# ---------------------------------------------------------------------------
# 2. Download ffmpeg sources and apply Flumixa patches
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
echo "==> Configuring (${ARCH})"

cd "$SRC_DIR"

# Apple's clang doesn't search Homebrew's prefix by default — pass it
# explicitly so ffmpeg's configure can find headers/libs (e.g. lame)
# that don't ship pkg-config descriptors.
CFLAGS="-arch ${ARCH} -mmacosx-version-min=11.0 -O2 -I${BREW_PREFIX}/include"
LDFLAGS="-arch ${ARCH} -mmacosx-version-min=11.0 -L${BREW_PREFIX}/lib"

./configure \
  --prefix="${WORK}/install" \
  --extra-version="flumixa-${BUILD_COMMIT}-${BUILD_DATE}" \
  --extra-cflags="${CFLAGS}" \
  --extra-ldflags="${LDFLAGS}" \
  --pkg-config-flags="--static" \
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
  --enable-videotoolbox \
  --enable-audiotoolbox \
  --disable-ffplay \
  --disable-libcurl \
  --disable-doc \
  --disable-debug

echo "==> Building (-j${JOBS})"
make -j"${JOBS}"

# ---------------------------------------------------------------------------
# 4. Package
# ---------------------------------------------------------------------------
echo "==> Packaging"
# ffprobe is produced by the same `make` invocation as ffmpeg (configure
# leaves it enabled by default). Bundle both — downstream consumers (the
# Wails desktop app) need ffprobe for media metadata extraction.
strip ffmpeg ffprobe
cp ffmpeg ffprobe "${DIST}/${PKG_NAME}/"

# Bundle every Homebrew-linked dylib alongside the binary and rewrite the
# binary's load commands to use @executable_path/lib/<name>. Without this
# step the binaries reference paths like /opt/homebrew/opt/libxml2/lib/...
# that don't exist on end-user machines (Homebrew itself usually doesn't
# ship .a archives, so --enable-static doesn't make these libs static —
# only ffmpeg's own modules become static). dylibbundler walks the dylib
# graph recursively, so transitive dependencies are bundled too.
echo "==> Bundling Homebrew dylibs via dylibbundler"
brew list dylibbundler >/dev/null 2>&1 || brew install dylibbundler

(
  cd "${DIST}/${PKG_NAME}"
  mkdir -p lib
  # -od: overwrite existing files, -b: bundle libs, -of: rewrite paths in
  # libs that already had them, -p: relative path the binary uses to find
  # bundled libs at runtime.
  dylibbundler -od -b -of -x ./ffmpeg  -d ./lib/ -p '@executable_path/lib/'
  dylibbundler -od -b -of -x ./ffprobe -d ./lib/ -p '@executable_path/lib/'
)

# Print versioning info into the package for easy verification.
"${DIST}/${PKG_NAME}/ffmpeg"  -version > "${DIST}/${PKG_NAME}/ffmpeg.version.txt"  2>&1 || true
"${DIST}/${PKG_NAME}/ffprobe" -version > "${DIST}/${PKG_NAME}/ffprobe.version.txt" 2>&1 || true

# Licence and where to get the corresponding source (GPL version 3).
cp "${SRC_DIR}/COPYING.GPLv3" "${DIST}/${PKG_NAME}/"
{
  echo "Homebrew formulae and their dependencies, bundled in lib/"
  echo "(sources: https://formulae.brew.sh/formula/<name>):"
  # --installed: the runtime dependencies recorded when each formula was installed.
  # shellcheck disable=SC2046 # one formula per word
  brew list --versions $(brew deps --installed --union "${BREW_LIBS[@]}") "${BREW_LIBS[@]}" | sort -u
} | sh "${REPO_ROOT}/scripts/source-info.sh" "${DIST}/${PKG_NAME}/SOURCE.txt"

sh "${REPO_ROOT}/scripts/check-build.sh" "${DIST}/${PKG_NAME}/ffmpeg"

( cd "$DIST" && tar -czf "${PKG_NAME}.tar.gz" "${PKG_NAME}" )

ls -lh "${DIST}/${PKG_NAME}.tar.gz"
echo "==> Done: ${DIST}/${PKG_NAME}.tar.gz"
