#!/usr/bin/env bash
# Exercise the shipped entrypoint while recording argv in place of the server.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test-entrypoint" <<'SH'
#!/bin/sh
printf '%s\n' "$@"
SH
chmod +x "$tmp/test-entrypoint"
run() {
  env -u DERP_VERIFY_CLIENT_URL -u DERP_VERIFY_CLIENTS -u DERP_EXTRA_ARGS "$@" docker run --rm \
    -v "$tmp/test-entrypoint:/usr/local/bin/derper:ro" \
    -e DERP_VERIFY_CLIENT_URL -e DERP_VERIFY_CLIENTS -e DERP_EXTRA_ARGS \
    "${image}" "${args[@]}"
}

image=${1:?pass a locally built derper image}
args=()
out=$(run)
grep -qx -- '--verify-clients=true' <<<"$out"
args=(derper)
out=$(run DERP_VERIFY_CLIENT_URL=https://admission.invalid)
grep -qx -- '--verify-clients=false' <<<"$out"
grep -qx -- 'https://admission.invalid' <<<"$out"
grep -qx -- '--verify-client-url-fail-open=false' <<<"$out"
args=(--verify-clients=false --verify-client-url=https://admission.invalid)
out=$(run)
grep -qx -- '--verify-client-url=https://admission.invalid' <<<"$out"
grep -qx -- '--verify-client-url-fail-open=false' <<<"$out"
args=()
out=$(run DERP_EXTRA_ARGS='--verify-clients=false --verify-client-url=https://admission.invalid')
grep -qx -- '--verify-client-url=https://admission.invalid' <<<"$out"
grep -qx -- '--verify-client-url-fail-open=false' <<<"$out"
echo '4 client admission configurations passed'
