#!/usr/bin/env bash
#
# Pack the FFmpeg source with the Flumixa patches applied (contrib/series), the
# corresponding source of the release binaries and images. The release workflow
# attaches it to every GitHub Release.
#
# Usage:
#   FFMPEG_VERSION=8.0.1 ./scripts/make-source-archive.sh
#
# Output: dist/ffmpeg-${FFMPEG_VERSION}-flumixa-src.tar.gz, containing
#   ffmpeg-${FFMPEG_VERSION}/  FFmpeg source, patches applied
#   patches/                   the patches and the series file that orders them
#   COPYING.GPLv3, SOURCE.txt

set -euo pipefail

: "${FFMPEG_VERSION:?FFMPEG_VERSION required (e.g. 8.0.1)}"
: "${BUILD_COMMIT:=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)}"
export FFMPEG_VERSION BUILD_COMMIT

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="ffmpeg-${FFMPEG_VERSION}-flumixa-src"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OUT="${WORK}/${NAME}"
TREE="${OUT}/ffmpeg-${FFMPEG_VERSION}"

mkdir -p "$OUT/patches" "${REPO_ROOT}/dist"

echo "==> Downloading ffmpeg ${FFMPEG_VERSION}"
curl -fsSL "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.gz" | tar -xz -C "$OUT"

echo "==> Applying patches"
while read -r p; do
  patch -d "$TREE" -p1 < "${REPO_ROOT}/contrib/$p"
  cp "${REPO_ROOT}/contrib/$p" "$OUT/patches/"
done < "${REPO_ROOT}/contrib/series"
cp "${REPO_ROOT}/contrib/series" "$OUT/patches/"

cp "${TREE}/COPYING.GPLv3" "$OUT/"
sh "${REPO_ROOT}/scripts/source-info.sh" "$OUT/SOURCE.txt" < /dev/null

tar -czf "${REPO_ROOT}/dist/${NAME}.tar.gz" -C "$WORK" "$NAME"
ls -lh "${REPO_ROOT}/dist/${NAME}.tar.gz"
echo "==> Done: ${REPO_ROOT}/dist/${NAME}.tar.gz"
