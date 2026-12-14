#!/usr/bin/env bash
#
# Build ffmpeg + ffprobe for Linux x86_64 that run on any glibc 2.35+
# distro (Debian 12+, Ubuntu 22.04+, Fedora 36+) with no extra packages.
#
# Strategy: build inside Ubuntu 22.04 (glibc 2.35). Ubuntu's -dev packages
# ship each library as .so and .a and the linker takes the .so, so ffmpeg
# links its third-party libraries (x264, x265, srt, ...) dynamically. Those
# go into lib/ next to the binaries, which find them through RUNPATH
# $ORIGIN/lib: the versions they were built against, whatever the distro
# has. Only glibc comes from the system; it doesn't work bundled, and a
# fully static glibc binary breaks NSS/getaddrinfo.
#
# dav1d is the exception: FFmpeg 9.1 needs dav1d 1.0.0 or later and Ubuntu
# 22.04 has 0.9.2, so it is built here from its release tarball and linked
# statically.
#
# Run inside an ubuntu:22.04 container. The release workflow does this
# via `container:` on a GitHub-hosted Linux runner.
#
# Usage:
#   FFMPEG_VERSION=9.1 BUILD_COMMIT=abc123 ./scripts/build-linux.sh
#
# Outputs:
#   dist/ffmpeg-${FFMPEG_VERSION}-linux-amd64.tar.gz
#   dist/ffmpeg-${FFMPEG_VERSION}-linux-amd64/ffmpeg
#   dist/ffmpeg-${FFMPEG_VERSION}-linux-amd64/ffprobe
#   dist/ffmpeg-${FFMPEG_VERSION}-linux-amd64/lib/  shared libraries they load
#   dist/ffmpeg-${FFMPEG_VERSION}-linux-amd64/COPYING.GPLv3, SOURCE.txt

set -euo pipefail

: "${FFMPEG_VERSION:?FFMPEG_VERSION required (e.g. 9.1)}"
: "${BUILD_COMMIT:=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}"
: "${BUILD_DATE:=$(date -u +'%Y-%m-%dT%H:%M:%SZ')}"
: "${JOBS:=$(nproc 2>/dev/null || echo 4)}"

ARCH=amd64
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${REPO_ROOT}/.work-linux-${ARCH}"
DIST="${REPO_ROOT}/dist"
PKG_NAME="ffmpeg-${FFMPEG_VERSION}-linux-${ARCH}"

mkdir -p "$WORK" "$DIST/${PKG_NAME}"

# ---------------------------------------------------------------------------
# 1. Install build dependencies
# ---------------------------------------------------------------------------
echo "==> Installing apt build dependencies"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
APT_TOOLS=(
  autoconf automake bash binutils build-essential cmake coreutils
  curl ca-certificates diffutils file g++ gcc git libtool make nasm
  patch patchelf pkg-config tar yasm
  meson ninja-build xz-utils
)
# Libraries ffmpeg is built against; SOURCE.txt lists them.
APT_LIBS=(
  zlib1g-dev libbz2-dev libssl-dev
  libfreetype-dev libharfbuzz-dev libxml2-dev
  libsrt-openssl-dev
  libx264-dev libx265-dev
  libvpx-dev
  libmp3lame-dev libopus-dev libvorbis-dev libogg-dev
  libaom-dev
  libxcb1-dev
  libbrotli-dev
)
apt-get install -y --no-install-recommends "${APT_TOOLS[@]}" "${APT_LIBS[@]}"

# dav1d from its release tarball (see the top of this file), linked statically:
# its prefix holds only libdav1d.a. SOURCE.txt names the tarball.
DAV1D_VERSION=1.5.5
DAV1D_SHA256=ca96b1d0ba3f01f55de7231d775892b64994ba061aaeeaaa4f662a390b3abf9e
DAV1D_URL="https://downloads.videolan.org/pub/videolan/dav1d/${DAV1D_VERSION}/dav1d-${DAV1D_VERSION}.tar.xz"
DAV1D_PREFIX="${WORK}/dav1d-${DAV1D_VERSION}-install"

if [ ! -f "${DAV1D_PREFIX}/lib/pkgconfig/dav1d.pc" ]; then
  echo "==> Building dav1d ${DAV1D_VERSION}"
  DAV1D_TAR="${WORK}/dav1d-${DAV1D_VERSION}.tar.xz"
  curl -fsSL "$DAV1D_URL" -o "$DAV1D_TAR"
  echo "${DAV1D_SHA256}  ${DAV1D_TAR}" | sha256sum -c -
  rm -rf "${WORK}/dav1d-${DAV1D_VERSION}"
  tar -xJ -C "$WORK" -f "$DAV1D_TAR"
  meson setup "${WORK}/dav1d-${DAV1D_VERSION}/build" "${WORK}/dav1d-${DAV1D_VERSION}" \
    --prefix="$DAV1D_PREFIX" --libdir=lib --buildtype=release \
    --default-library=static -Denable_tools=false -Denable_tests=false
  ninja -C "${WORK}/dav1d-${DAV1D_VERSION}/build" install
fi
export PKG_CONFIG_PATH="${DAV1D_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"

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

# `-static-libgcc` and `-static-libstdc++` link ffmpeg's own C and C++
# runtime statically. We DON'T pass `-static` overall — that would also try
# to statically link libc, which in glibc-land is fragile (NSS/iconv plugins
# won't load). The third-party libraries end up linked dynamically and are
# bundled in lib/ below.
./configure \
  --prefix="${WORK}/install" \
  --extra-version="flumixa-${BUILD_COMMIT}-${BUILD_DATE}" \
  --extra-cflags="-O2" \
  --extra-ldflags="-static-libgcc -static-libstdc++" \
  --extra-libs="-lpthread -lm -lz -ldl" \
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
  --disable-ffplay \
  --disable-libcurl \
  --disable-doc \
  --disable-debug

echo "==> Building (-j${JOBS})"
make -j"${JOBS}"

# ---------------------------------------------------------------------------
# 4. Verify and package
# ---------------------------------------------------------------------------
echo "==> Linkage report"
for bin in ffmpeg ffprobe; do
  echo "-- $bin --"
  file "./$bin"
  ldd "./$bin" || true
done

echo "==> Packaging"
strip ffmpeg ffprobe
PKG="${DIST}/${PKG_NAME}"
rm -rf "${PKG:?}/lib"
mkdir -p "$PKG/lib"
cp ffmpeg ffprobe "$PKG/"

# glibc's own libraries: the only ones the package takes from the system.
is_glibc() {
  case $1 in
    linux-vdso.so.*|ld-linux-*.so.*|libc.so.*|libm.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libresolv.so.*|libutil.so.*) return 0 ;;
  esac
  return 1
}

# Every other shared library the binaries load, their dependencies
# included (ldd lists the whole tree), goes into lib/.
BUNDLED=()
while read -r name path; do
  is_glibc "$name" && continue
  cp -L "$path" "$PKG/lib/$name"
  BUNDLED+=("$path")
done < <(ldd ffmpeg ffprobe | awk '$2 == "=>" && $3 ~ /^\// {print $1, $3}' | sort -u)
echo "    bundled ${#BUNDLED[@]} libraries in lib/"

# RUNPATH applies to an object's own dependencies only, so the binaries look
# in $ORIGIN/lib and each library in its own directory.
# shellcheck disable=SC2016 # $ORIGIN is for the dynamic loader, not the shell
for bin in ffmpeg ffprobe; do patchelf --set-rpath '$ORIGIN/lib' "$PKG/$bin"; done
# shellcheck disable=SC2016
for lib in "$PKG"/lib/*; do patchelf --set-rpath '$ORIGIN' "$lib"; done

echo "==> Linkage of the package"
ldd "$PKG/ffmpeg" "$PKG/ffprobe"
# Anything not found, or found outside lib/ and not glibc, would be missing
# on a user's machine.
stray=$(ldd "$PKG/ffmpeg" "$PKG/ffprobe" | awk '$2 == "=>" {print $1, $3}' | sort -u |
  while read -r name path; do
    is_glibc "$name" && continue
    case $path in ("$PKG/lib/"*) ;; (*) echo "$name => $path" ;; esac
  done)
if [ -n "$stray" ]; then
  echo "build-linux: the package loads libraries from outside lib/:" >&2
  echo "$stray" >&2
  exit 1
fi

"$PKG/ffmpeg"  -version > "$PKG/ffmpeg.version.txt"  2>&1 || true
"$PKG/ffprobe" -version > "$PKG/ffprobe.version.txt" 2>&1 || true

# The packages the bundled libraries come from. dpkg knows the file a soname
# links to, under /lib or /usr/lib (usr-merged tree): look it up by name.
RUNTIME_PKGS=()
for path in "${BUNDLED[@]}"; do
  file=$(basename "$(readlink -f "$path")")
  pkg=$(dpkg -S "*/$file" 2>/dev/null | head -1 | cut -d: -f1) || true
  if [ -n "$pkg" ]; then
    RUNTIME_PKGS+=("$pkg")
  else
    echo "build-linux: no package owns $file" >&2
    exit 1
  fi
done
mapfile -t RUNTIME_PKGS < <(printf '%s\n' "${RUNTIME_PKGS[@]}" | sort -u)

# Licence and where to get the corresponding source (GPL version 3).
cp "${SRC_DIR}/COPYING.GPLv3" "$PKG/"
{
  echo "Ubuntu 22.04 packages ffmpeg is built against, and those whose shared"
  echo "libraries are bundled in lib/"
  echo "(sources: apt-get source <source package>, https://launchpad.net/ubuntu/+source/<source package>):"
  # shellcheck disable=SC2016 # dpkg-query format, not shell expansion
  dpkg-query -W -f='${Package} ${Version} (source package: ${source:Package})\n' "${APT_LIBS[@]}" "${RUNTIME_PKGS[@]}" | sort -u
  echo
  echo "Built from its release tarball and linked statically:"
  echo "dav1d ${DAV1D_VERSION}: ${DAV1D_URL} (sha256 ${DAV1D_SHA256})"
} | sh "${REPO_ROOT}/scripts/source-info.sh" "$PKG/SOURCE.txt"

sh "${REPO_ROOT}/scripts/check-build.sh" "$PKG/ffmpeg"

( cd "$DIST" && tar -czf "${PKG_NAME}.tar.gz" "${PKG_NAME}" )

ls -lh "${DIST}/${PKG_NAME}.tar.gz"
echo "==> Done: ${DIST}/${PKG_NAME}.tar.gz"
