#!/usr/bin/env bash
# Exercise the registry decisions without publishing or requiring Docker.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

export PATH="$tmp:$PATH" GITHUB_OUTPUT="$tmp/output"
export ALPINE_REF=alpine:3.24 IMAGE=ghcr.io/test/derper IMAGE_TAG=v1-go1 GO_VERSION=1
export FORCE=false STABLE=true
export BASE="sha256:$(printf 'a%.0s' {1..64})" TAG="sha256:$(printf 'b%.0s' {1..64})"
export PUBLISHED_BASE=$BASE LATEST=$TAG

cat > "$tmp/docker" <<'MOCK'
#!/usr/bin/env bash
case "$4" in
  "$ALPINE_REF") digest=$BASE ;;
  "docker.io/library/golang:$GO_VERSION") digest=${GO_DIGEST:-$TAG} ;;
  "$IMAGE:$IMAGE_TAG") digest=${TARGET_DIGEST:-$TAG} ;;
  "$IMAGE:latest") digest=$LATEST ;;
  *) exit 1 ;;
esac
case "$digest" in
  missing) echo 'manifest unknown' >&2; exit 1 ;;
  error) echo 'registry access denied' >&2; exit 1 ;;
esac
jq -n --arg digest "$digest" --arg base "$PUBLISHED_BASE" '{digest:$digest,annotations:{"org.opencontainers.image.base.digest":$base}}'
MOCK
chmod +x "$tmp/docker"

expect() {
  local expected=$1
  shift
  : > "$GITHUB_OUTPUT"
  env "$@" bash "$here/decide-build.sh"
  grep -qx "build=$expected" "$GITHUB_OUTPUT"
  grep -qx "alpine_digest=$BASE" "$GITHUB_OUTPUT"
}

expect false
expect true TARGET_DIGEST=missing
expect true PUBLISHED_BASE="$TAG"
expect true LATEST=missing
expect true LATEST="$BASE"
expect false STABLE=false LATEST=error
expect true FORCE=true
expect false GO_DIGEST=missing
if TARGET_DIGEST=error bash "$here/decide-build.sh"; then
  echo 'registry error was treated as a build decision' >&2
  exit 1
fi
echo '9 registry decision cases passed'
