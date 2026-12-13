#!/bin/sh
# Smoke test run by Argo CD (Sync hook) before production traffic is switched.
# Tests the slot in TARGET_SLOT through its fixed Service chain-<slot>.
#
# It calls the chain several times, so it reaches several of the slot's pods,
# and checks every answer:
#   - all three services answered (a -> b -> c);
#   - they all ran in the same pod (the chain never left the pod);
#   - they all report the same version (no mixed release);
#   - every service has finished loading its data.
# Any failure exits non-zero, which fails the hook and stops the Argo CD sync
# before chain-active is switched.
set -eu

: "${TARGET_SLOT:?TARGET_SLOT must be set (blue or green)}"
URL="${SMOKE_TEST_URL:-http://chain-${TARGET_SLOT}:8080/api/chain}"
# 9 calls: with 3 pods behind the Service, normally every pod is hit.
CALLS="${SMOKE_TEST_CALLS:-9}"

echo "Smoke test against ${URL} (${CALLS} calls)"

i=1
while [ "$i" -le "$CALLS" ]; do
  if ! body="$(curl -sS --fail --max-time 10 "$URL")"; then
    echo "FAIL call ${i}: no successful answer from ${URL}" >&2
    exit 1
  fi

  if ! echo "$body" | jq -e '
      .service == "service-a"
      and .downstream.service == "service-b"
      and .downstream.downstream.service == "service-c"
      and .pod == .downstream.pod and .pod == .downstream.downstream.pod
      and .version == .downstream.version and .version == .downstream.downstream.version
      and .loadedAt != null and .downstream.loadedAt != null
      and .downstream.downstream.loadedAt != null' > /dev/null; then
    echo "FAIL call ${i}: unexpected answer:" >&2
    echo "$body" >&2
    exit 1
  fi

  echo "OK call ${i}: $(echo "$body" | jq -r '"pod \(.pod), version \(.version)"')"
  i=$((i + 1))
done

echo "Smoke test passed for slot ${TARGET_SLOT}"
