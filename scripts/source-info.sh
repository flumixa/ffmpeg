#!/bin/sh
# Writes SOURCE.txt for an ffmpeg build: where to get its corresponding source
# (GPL version 3, section 6). Every release archive and Docker image carries it
# next to COPYING.GPLv3; the source archive of each release carries it too.
#
# Usage: FFMPEG_VERSION=8.0.1 BUILD_COMMIT=abc1234 source-info.sh OUT_FILE < libraries
# stdin: the third-party libraries of this build as the caller lists them
#        (package manager, names, versions, where their sources are). May be empty.
set -eu

: "${FFMPEG_VERSION:?FFMPEG_VERSION required}"
out=${1:?output file required}
commit=${BUILD_COMMIT:-unknown}
repo=https://github.com/flumixa/ffmpeg
series="$(dirname "$0")/../contrib/series"
libraries=$(cat)

{
  cat <<EOF
FFmpeg ${FFMPEG_VERSION}, built by ${repo} at commit ${commit}.
License: GNU General Public License version 3 or later, see COPYING.GPLv3.

Corresponding source
  FFmpeg ${FFMPEG_VERSION}: https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.gz
  Patches applied to it, in this order (contrib/ of the build repository):
EOF
  sed 's/^/    /' "$series"
  cat <<EOF
  The same source with the patches applied is attached to every release
  of the build repository as ffmpeg-${FFMPEG_VERSION}-flumixa-src.tar.gz: ${repo}/releases
  Build scripts and patches at the build commit: ${repo}/tree/${commit}
EOF
  if [ -n "$libraries" ]; then
    printf '\nThird-party libraries in this build\n'
    printf '%s\n' "$libraries" | sed 's/^/  /'
  fi
} >"$out"
