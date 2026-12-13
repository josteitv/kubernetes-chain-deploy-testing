#!/usr/bin/env bash
# Simulates a Kubernetes node upgrade of the whole chain pool and checks the
# requirements while it runs:
#   - the live slot never has fewer than (replicas - 1) Ready chains,
#   - requests to chain-active never fail.
#
# Each chain node is drained (as an upgrade would), then uncordoned ("upgraded
# node is back"). The script waits for the live slot to be complete again
# before the next node, like the runbook (docs/node-upgrades.md).
#
# Expect ~3-4 min per node that hosts a live chain; empty nodes are instant.
#
# Usage: local/test-node-upgrade.sh [namespace]    (default: chain)
# Requires: kubectl, pointing at the test cluster.
set -euo pipefail

NS="${1:-chain}"
WORK="$(mktemp -d)"

live="$(kubectl -n "$NS" get service chain-active -o jsonpath='{.spec.selector.slot}')"
deploy="chain-${live}"
desired="$(kubectl -n "$NS" get deployment "$deploy" -o jsonpath='{.spec.replicas}')"
minimum=$(( desired - 1 ))

echo "Live slot: ${live} (${deploy}, ${desired} chains; must never drop below ${minimum})"
if (( desired < 3 )); then
  echo "The live slot runs ${desired} chains; the test needs 3." >&2
  exit 1
fi

wait_complete() {
  kubectl -n "$NS" wait "deployment/${deploy}" \
    --for=jsonpath='{.status.readyReplicas}'="${desired}" --timeout=10m > /dev/null
}

echo "Waiting until all ${desired} chains are Ready ..."
wait_complete

cleanup() {
  kill "${sampler:-}" 2> /dev/null || true
  kubectl -n "$NS" delete pod chain-monitor --ignore-not-found --wait=false > /dev/null
  # Never leave nodes cordoned if the test is interrupted.
  kubectl uncordon -l pool=chain > /dev/null 2>&1 || true
}
trap cleanup EXIT

# Monitor: calls the production Service once a second from inside the
# cluster and logs OK/FAIL. Runs on the system node (it doesn't tolerate the
# chain taint), so the drains never touch it.
kubectl -n "$NS" delete pod chain-monitor --ignore-not-found > /dev/null
kubectl -n "$NS" run chain-monitor --image=curlimages/curl:8.11.1 --restart=Never --command -- \
  sh -c 'while true; do
           if curl -sf -m 3 -o /dev/null http://chain-active:8080/api/chain;
           then echo "$(date +%H:%M:%S) OK"; else echo "$(date +%H:%M:%S) FAIL"; fi
           sleep 1
         done' > /dev/null
kubectl -n "$NS" wait pod/chain-monitor --for=condition=Ready --timeout=2m > /dev/null

# Sampler: records the live slot's Ready chains every 5 seconds.
(
  while true; do
    ready="$(kubectl -n "$NS" get deployment "$deploy" -o jsonpath='{.status.readyReplicas}' 2> /dev/null || true)"
    echo "$(date +%T) ${ready:-0}"
    sleep 5
  done
) > "${WORK}/ready.log" &
sampler=$!

start_all=$(date +%s)
for node in $(kubectl get nodes -l pool=chain -o jsonpath='{.items[*].metadata.name}'); do
  chains="$(kubectl -n "$NS" get pods -l app=chain --field-selector "spec.nodeName=${node}" \
    -o jsonpath='{.items[*].metadata.name}')"
  echo ""
  echo "=== ${node} ($(date +%T)) chains: ${chains:-none}"

  start=$(date +%s)
  # Same as a managed upgrade: evict via the API, which respects the PDB.
  # A blocked eviction is retried until the timeout; 10m covers the ~4 min
  # a replacement chain needs, plus margin.
  kubectl drain "$node" --ignore-daemonsets --delete-emptydir-data --timeout=10m > "${WORK}/drain.log" 2>&1 \
    || { cat "${WORK}/drain.log"; echo "Drain of ${node} failed" >&2; exit 1; }
  echo "    drained after $(( $(date +%s) - start ))s"

  # The "upgraded" node comes back.
  kubectl uncordon "$node" > /dev/null

  wait_complete
  echo "    live slot complete again after $(( $(date +%s) - start ))s"
done

sleep 5
kill "$sampler" 2> /dev/null || true
kubectl -n "$NS" logs chain-monitor > "${WORK}/monitor.log"

lowest="$(awk '{print $2}' "${WORK}/ready.log" | sort -n | head -1)"
ok="$(grep -c ' OK$' "${WORK}/monitor.log" || true)"
failed="$(grep -c ' FAIL$' "${WORK}/monitor.log" || true)"

echo ""
echo "=== Result after $(( ($(date +%s) - start_all) / 60 )) min"
echo "Lowest number of Ready chains: ${lowest} (required: >= ${minimum})"
echo "Requests to chain-active:      ${ok} OK, ${failed} failed"
echo "Logs: ${WORK}"

if (( lowest < minimum )) || (( failed > 0 )); then
  echo "FAILED"
  grep ' FAIL$' "${WORK}/monitor.log" | head -20 || true
  exit 1
fi
echo "PASSED"
