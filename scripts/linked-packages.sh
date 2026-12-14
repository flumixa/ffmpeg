#!/bin/sh
# Lists the distribution packages (name, version) that provide the shared
# libraries a binary links against. The Dockerfiles put this list into
# SOURCE.txt. Works on Alpine (apk) and Debian/Ubuntu (dpkg); a library that no
# package owns (built from source in the Dockerfile) is listed by its path.
#
# Usage: linked-packages.sh /usr/bin/ffmpeg
set -eu

ldd "${1:?binary required}" | awk '$2 == "=>" && $3 ~ /^\// {print $3}' | while read -r lib; do
  real=$(realpath "$lib")
  pkg=
  if command -v apk >/dev/null 2>&1; then
    pkg=$(apk info --who-owns "$real" 2>/dev/null | sed -n 's/.* is owned by //p')
  else
    # Merged-/usr systems may register the file under /lib instead of /usr/lib.
    owner=$({ dpkg -S "$real" || dpkg -S "${real#/usr}"; } 2>/dev/null | head -n 1 | cut -d: -f1)
    if [ -n "$owner" ]; then
      pkg=$(dpkg-query -W -f='${Package} ${Version} (source package: ${source:Package})' "$owner")
    fi
  fi
  echo "${pkg:-$lib (not from a package)}"
done | sort -u
