#!/usr/bin/env bash
# Build metadata for the Docker image workflows (.github/workflows/build_base_*.yaml).
# Run after checkout. Appends to $GITHUB_ENV:
#   BUILD_DATE, BUILD_COMMIT  passed to the Dockerfile as build args; they end up in
#                             --extra-version, so `ffmpeg -buildconf` shows the build commit.
#   RELEASE_TAG               on a tag push only: the per-release image tag, e.g.
#                             sharapov/flumixa-base:ffmpeg8.0.1-alpine3.23.2-flumixa-6
#                             for git tag v8.0.1-flumixa-6. Every release rewrites the
#                             floating tags (IMAGE_TAG, *-latest); this one is never
#                             rewritten, so consumers pin it.
#
# Input (env): IMAGE_TAG (the floating tag, the per-release tag extends it), FFMPEG_VERSION,
# plus GITHUB_EVENT_NAME, GITHUB_REF_NAME and GITHUB_ENV, which GitHub Actions sets.
set -euo pipefail

: "${IMAGE_TAG:?}" "${FFMPEG_VERSION:?}" "${GITHUB_ENV:?}"

{
  echo "BUILD_DATE=$(date -u +'%Y-%m-%dT%H:%M:%SZ')"
  echo "BUILD_COMMIT=$(git rev-parse --short HEAD)"
} >> "$GITHUB_ENV"

# workflow_dispatch is a test build that pushes nothing, so it gets no release tag.
[ "${GITHUB_EVENT_NAME:-}" = push ] || exit 0

release="${GITHUB_REF_NAME#"v${FFMPEG_VERSION}-"}"
if [ "$release" = "$GITHUB_REF_NAME" ] || [ -z "$release" ]; then
  echo "::error::git tag $GITHUB_REF_NAME must look like v${FFMPEG_VERSION}-<release>: this job builds ffmpeg $FFMPEG_VERSION"
  exit 1
fi
tag="$IMAGE_TAG-$release"

# Never push over an existing per-release tag. If the registry cannot be asked,
# fail as well rather than risk rewriting a tag that may exist.
if out=$(docker buildx imagetools inspect "$tag" 2>&1); then
  echo "::error::$tag already exists. Per-release tags are never rewritten: push a new git tag"
  exit 1
fi
case "$out" in
  *"not found"*) ;;
  *)
    echo "::error::could not check whether $tag exists: $out"
    exit 1
    ;;
esac

echo "RELEASE_TAG=$tag" >> "$GITHUB_ENV"
