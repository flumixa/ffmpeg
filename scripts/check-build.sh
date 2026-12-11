#!/bin/sh
# Fails unless an ffmpeg build is redistributable under GPL version 3 and has
# what Flumixa relies on. Run by the final stage of every Dockerfile and at the
# end of every scripts/build-*.sh, so a bad build never gets published.
#
# Usage: check-build.sh [path/to/ffmpeg]   (default: ffmpeg from PATH)
set -eu

ff=${1:-ffmpeg}

fail() {
  echo "check-build: $*" >&2
  exit 1
}

# Windows builds print CRLF line endings.
run() { "$ff" -hide_banner "$@" 2>&1 | tr -d '\r'; }

"$ff" -hide_banner -version >/dev/null 2>&1 || fail "$ff does not run"

case $(run -buildconf) in
  *--enable-nonfree*) fail "built with --enable-nonfree" ;;
esac

# Codec and protocol names are the second / first column of these listings.
encoders=$(run -encoders | awk '{print $2}')
decoders=$(run -decoders | awk '{print $2}')
protocols=$(run -protocols | awk '{print $1}')

if printf '%s\n%s\n' "$encoders" "$decoders" | grep -q '^libfdk'; then
  fail "libfdk_aac is compiled in"
fi

run -L | grep -q 'either version 3 of the License' ||
  fail "licence is not GPL version 3 or later"

for e in aac libopus libx264; do
  printf '%s\n' "$encoders" | grep -qx "$e" || fail "encoder $e is missing"
done

for p in rtmps tls https; do
  printf '%s\n' "$protocols" | grep -qx "$p" || fail "protocol $p is missing"
done

echo "check-build: OK ($ff)"
