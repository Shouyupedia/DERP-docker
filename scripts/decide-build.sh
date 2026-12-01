#!/usr/bin/env bash
# Compare the registry's image indexes before spending a multi-platform build.
set -euo pipefail

inspect() {
  local result
  if result=$(docker buildx imagetools inspect "$1" --format '{{json .Manifest}}' 2>&1); then
    jq -ce 'select(.digest | test("^sha256:[0-9a-f]{64}$"))' <<<"$result"
  elif grep -qiE 'manifest unknown|: not found|404 Not Found' <<<"$result"; then
    echo '{}'
  else
    echo "Could not inspect $1: $result" >&2
    return 1
  fi
}

alpine=$(inspect "$ALPINE_REF")
alpine_digest=$(jq -er '.digest' <<<"$alpine")
golang=$(inspect "docker.io/library/golang:$GO_VERSION")
build=true
if [[ "$golang" == '{}' ]]; then
  build=false
  reason="Go image $GO_VERSION is not published yet"
elif [[ "$FORCE" == true ]]; then
  reason='Forced rebuild'
else
  target=$(inspect "$IMAGE:$IMAGE_TAG")
  if [[ $(jq -r '.annotations["org.opencontainers.image.base.digest"]' <<<"$target") != "$alpine_digest" ]]; then
    reason='Version tag missing or Alpine digest changed'
  else
    build=false
    reason='Published image is current'
    if [[ "$STABLE" == true ]]; then
      latest=$(inspect "$IMAGE:latest")
      if [[ $(jq -r '.digest' <<<"$target") != "$(jq -r '.digest' <<<"$latest")" ]]; then
        build=true
        reason='Stable version tag and latest differ'
      fi
    fi
  fi
fi
printf 'build=%s\nreason=%s\nalpine_digest=%s\n' "$build" "$reason" "$alpine_digest" >> "$GITHUB_OUTPUT"
echo "$reason"
