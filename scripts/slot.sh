#!/usr/bin/env bash
# Blue-green operations for the service chain, done as Git commits.
# Argo CD syncs each commit: it updates the slots (wave 0), waits until they
# are Healthy, runs the smoke test against the target slot (wave 1) and only
# then applies chain-active (wave 2).
#
# Usage:
#   scripts/slot.sh status
#   scripts/slot.sh deploy   <version>   new version to the idle slot, no traffic switch
#   scripts/slot.sh switch               send traffic to the idle slot
#   scripts/slot.sh release  <version>   deploy + switch in one commit
#   scripts/slot.sh rollback             send traffic back to the previous slot
#   scripts/slot.sh retire               scale the idle slot to 0
#
# Edits k8s/kustomization.yaml (version and chains per slot) and
# k8s/active-service.yaml (the live slot).
#
# Environment:
#   REGISTRY  where the images are, e.g. ghcr.io/my-org (the Deploy workflow
#             sets it). Default: registry.example.com
#
# Requires: kustomize, yq (v4, mikefarah), git.

# Stop on the first error, on unset variables and on failures inside pipes,
# so a half-edited manifest is never committed.
set -euo pipefail

REGISTRY="${REGISTRY:-registry.example.com}"
SERVICES="service-a service-b service-c"
REPLICAS=3   # normal chain count; the PDB keeps at least REPLICAS-1 during drains

usage() { sed -n '2,22p' "$0"; exit 1; }
[[ $# -ge 1 ]] || usage

# Several tools are called "yq". The Python one (a jq wrapper) has different
# output and in-place behaviour and would corrupt the manifests.
# Here-string, not a pipe: with pipefail, `grep -q` quitting early could make
# the pipe fail even when the right yq is installed.
if ! grep -q mikefarah <<< "$(yq --version 2>&1)"; then
  echo "This script needs yq v4 by mikefarah (https://github.com/mikefarah/yq)." >&2
  exit 1
fi

CMD="$1"
VERSION="${2:-}"
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
DIR="$(cd "${SCRIPTS}/../k8s" && pwd)"
cd "${DIR}"

active_slot()   { yq '.spec.selector.slot' active-service.yaml; }
other_slot()    { [[ "$1" == "blue" ]] && echo green || echo blue; }
slot_replicas() { yq ".replicas[] | select(.name == \"chain-$1\") | .count" kustomization.yaml; }
slot_version()  { yq ".images[] | select(.name == \"service-a-$1\") | .newTag" kustomization.yaml; }

ACTIVE="$(active_slot)"
IDLE="$(other_slot "${ACTIVE}")"

set_active() {
  yq -i ".spec.selector.slot = \"$1\"" active-service.yaml
}

# Edits with yq instead of `kustomize edit`: kustomize edit rewrites the whole
# file (re-sorts lists, re-indents, moves comments onto the wrong keys), so
# every deploy commit would be a noisy diff and the comments would drift.
# yq changes only the one value.

# set_image <name> <registry/image> <tag>: the entry must already exist, so a
# typo can't add an image entry that matches nothing.
set_image() {
  local name="$1" image="$2" tag="$3"
  [[ "$(yq "[.images[] | select(.name == \"${name}\")] | length" kustomization.yaml)" == "1" ]] \
    || { echo "No images entry '${name}' in ${DIR}/kustomization.yaml." >&2; exit 1; }
  # Tag always double-quoted: unquoted, a tag like 2.0 would be read as a number.
  yq -i "(.images[] | select(.name == \"${name}\")) |= (.newName = \"${image}\" | .newTag = \"${tag}\" | .newTag style=\"double\")" kustomization.yaml
}

# set_replicas <deployment> <count>: same rule, the entry must already exist.
set_replicas() {
  local name="$1" count="$2"
  [[ "$(yq "[.replicas[] | select(.name == \"${name}\")] | length" kustomization.yaml)" == "1" ]] \
    || { echo "No replicas entry '${name}' in ${DIR}/kustomization.yaml." >&2; exit 1; }
  yq -i "(.replicas[] | select(.name == \"${name}\")).count = ${count}" kustomization.yaml
}

deploy_to_idle() {
  [[ -n "${VERSION}" ]] || { echo "Version missing." >&2; exit 1; }
  # A warm idle slot is the rollback target of the PREVIOUS release. Deploying
  # over it gives that up, and it needs an extra node per chain while the
  # pods are replaced. Normally you retire first.
  if [[ "$(slot_replicas "${IDLE}")" != "0" ]]; then
    echo "Note: idle slot ${IDLE} still runs $(slot_version "${IDLE}") and will be replaced." >&2
  fi
  # All three images get the same version: the chain is one pod and is
  # always released as a whole.
  for svc in ${SERVICES}; do
    set_image "${svc}-${IDLE}" "${REGISTRY}/${svc}" "${VERSION}"
  done
  # The smoke test is released together with the services, so a test that
  # checks something new is in place when the new version is tested.
  set_image chain-smoke-test "${REGISTRY}/chain-smoke-test" "${VERSION}"
  set_replicas "chain-${IDLE}" "${REPLICAS}"
}

require_running() {
  # Switching to a slot without pods would send production traffic nowhere.
  # (Argo CD would also stop at the smoke test, but fail early and clearly.)
  if [[ "$(slot_replicas "$1")" != "${REPLICAS}" ]]; then
    echo "Slot $1 is not running ${REPLICAS} chains; refusing to switch to it." >&2
    exit 1
  fi
}

commit() {
  # Render and check before committing, so broken manifests never reach
  # Argo CD (commits pushed by the workflow don't trigger the validation
  # workflow, so this is the check for them).
  local rendered
  rendered="$(mktemp)"
  kustomize build . > "${rendered}"
  "${SCRIPTS}/check-manifests.sh" "${rendered}" > /dev/null \
    || { "${SCRIPTS}/check-manifests.sh" "${rendered}" | grep ERROR >&2; exit 1; }
  rm -f "${rendered}"
  git add kustomization.yaml active-service.yaml
  git commit -m "chain: $1"
  # Someone may have pushed (e.g. code changes) since the checkout. Rebase
  # this one commit on top instead of failing the push.
  git pull --rebase --quiet
  git push --quiet
  local sha
  sha="$(git rev-parse HEAD)"
  echo "Pushed ${sha}: chain: $1"
}

case "${CMD}" in
  status)
    echo "live: ${ACTIVE} ($(slot_version "${ACTIVE}"), $(slot_replicas "${ACTIVE}") chains)"
    echo "idle: ${IDLE} ($(slot_version "${IDLE}"), $(slot_replicas "${IDLE}") chains)"
    ;;
  deploy)
    # The idle slot gets the new version. Traffic stays on the live slot, so
    # you can test chain-<idle> yourself before deciding to switch.
    deploy_to_idle
    commit "deploy ${VERSION} to ${IDLE} (live stays ${ACTIVE})"
    ;;
  switch)
    require_running "${IDLE}"
    set_active "${IDLE}"
    commit "switch traffic ${ACTIVE} -> ${IDLE} ($(slot_version "${IDLE}"))"
    ;;
  release)
    # One commit: Argo CD waits ~4 min for the new slot, smoke-tests it and
    # switches. If loading or the test fails, the switch never happens.
    deploy_to_idle
    set_active "${IDLE}"
    commit "release ${VERSION}: ${ACTIVE} -> ${IDLE}"
    ;;
  rollback)
    # The previous slot is still running unless it was retired, so the
    # switch back only waits for the smoke test, not for a new load.
    require_running "${IDLE}"
    set_active "${IDLE}"
    commit "rollback ${ACTIVE} -> ${IDLE} ($(slot_version "${IDLE}"))"
    ;;
  retire)
    # Frees the idle slot's nodes once the live version is confirmed. After
    # this, a rollback means a new deploy (~4 min) instead of a switch.
    set_replicas "chain-${IDLE}" 0
    commit "retire ${IDLE} ($(slot_version "${IDLE}"))"
    ;;
  *)
    usage
    ;;
esac
