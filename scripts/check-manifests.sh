#!/usr/bin/env bash
# Checks the blue/green wiring of the rendered manifests (k8s/). Schema validation
# (kubeconform) can't see these mistakes, but each of them would break a
# release or the "at least 2 chains" guarantee.
#
# Usage: kustomize build k8s > rendered.yaml
#        scripts/check-manifests.sh rendered.yaml
#
# Requires: yq v4 (mikefarah).
set -euo pipefail

FILE="${1:?Usage: $0 <rendered.yaml>}"
errors=0

# Value of a yq expression on the rendered resource of a given kind and name.
get() {
  local kind="$1" name="$2" expr="$3"
  # Two steps: yq evaluates an expression once per document, and a collecting
  # expression ([...], length) yields a result even for documents the
  # select() dropped. Picking the one document first avoids those extra lines.
  yq "select(.kind == \"${kind}\" and .metadata.name == \"${name}\")" "$FILE" | yq "$expr"
}

expect() {
  local what="$1" actual="$2" expected="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "ok    ${what}"
  else
    echo "ERROR ${what}: expected '${expected}', got '${actual}'"
    errors=$((errors + 1))
  fi
}

for slot in blue green; do
  # Each slot must only ever select its own pods. If the slot label were
  # missing from a selector, blue's PDB or Service would also count or route
  # to green's pods.
  expect "Deployment chain-${slot}: selector slot" \
    "$(get Deployment "chain-${slot}" '.spec.selector.matchLabels.slot')" "$slot"
  expect "Deployment chain-${slot}: pod label slot" \
    "$(get Deployment "chain-${slot}" '.spec.template.metadata.labels.slot')" "$slot"
  expect "PodDisruptionBudget chain-${slot}: selector slot" \
    "$(get PodDisruptionBudget "chain-${slot}" '.spec.selector.matchLabels.slot')" "$slot"
  expect "Service chain-${slot}: selector slot" \
    "$(get Service "chain-${slot}" '.spec.selector.slot')" "$slot"

  # kubectl and Kustomize patches find both slots' Deployments by this
  # label. Without it such a patch silently matches nothing.
  expect "Deployment chain-${slot}: label app" \
    "$(get Deployment "chain-${slot}" '.metadata.labels.app')" "chain"

  # Every spread constraint must count only this slot's pods, otherwise blue
  # and green pods are spread as one group. And no key may appear both in
  # matchLabelKeys and in labelSelector: the API server accepts such a
  # Deployment but rejects every pod it creates, so the slot never starts.
  expect "Deployment chain-${slot}: topology spread selectors slot" \
    "$(get Deployment "chain-${slot}" \
      '[.spec.template.spec.topologySpreadConstraints[].labelSelector.matchLabels.slot] | unique | join(",")')" "$slot"
  # $sel and $key are yq variables, not shell ones: single quotes on purpose.
  # shellcheck disable=SC2016
  expect "Deployment chain-${slot}: matchLabelKeys not also in labelSelector" \
    "$(get Deployment "chain-${slot}" \
      '[.spec.template.spec.topologySpreadConstraints[] | (.labelSelector.matchLabels // {}) as $sel | (.matchLabelKeys // [])[] | . as $key | select($sel | has($key))] | length')" "0"

  # Settings the 2-chain guarantee and the slow startup depend on.
  expect "PodDisruptionBudget chain-${slot}: maxUnavailable" \
    "$(get PodDisruptionBudget "chain-${slot}" '.spec.maxUnavailable')" "1"
  expect "Deployment chain-${slot}: maxUnavailable" \
    "$(get Deployment "chain-${slot}" '.spec.strategy.rollingUpdate.maxUnavailable')" "0"

  # The progress deadline must cover the slowest start the app still accepts:
  # JVM start (startup probe budget, 180s) + CHAIN_WARMUP_TIMEOUT +
  # minReadySeconds (30s). Otherwise a slow but healthy release is marked as
  # failed. Catches a longer warm-up set without raising the deadline.
  deadline="$(get Deployment "chain-${slot}" '.spec.progressDeadlineSeconds')"
  for timeout in $(get Deployment "chain-${slot}" \
      '[.spec.template.spec.initContainers[], .spec.template.spec.containers[]] | map(.env[] | select(.name == "CHAIN_WARMUP_TIMEOUT") | .value) | join(" ")'); do
    # Spring's simple duration format as used in the manifests: 300s, 5m, 1h.
    case "$timeout" in
      *s) seconds="${timeout%s}" ;;
      *m) seconds=$(( ${timeout%m} * 60 )) ;;
      *h) seconds=$(( ${timeout%h} * 3600 )) ;;
      *)  seconds=-1 ;;
    esac
    if (( seconds < 0 )); then
      echo "ERROR Deployment chain-${slot}: can't read CHAIN_WARMUP_TIMEOUT '${timeout}' (use s, m or h)"
      errors=$((errors + 1))
    elif (( deadline < 180 + seconds + 30 )); then
      echo "ERROR Deployment chain-${slot}: progressDeadlineSeconds ${deadline} < $(( 180 + seconds + 30 )) (CHAIN_WARMUP_TIMEOUT ${timeout})"
      errors=$((errors + 1))
    else
      echo "ok    Deployment chain-${slot}: progressDeadlineSeconds ${deadline} covers CHAIN_WARMUP_TIMEOUT ${timeout}"
    fi
  done

  # Each slot must run its own images (renamed per slot, then set by
  # `images:` in k8s/kustomization.yaml). A leftover placeholder means that
  # list doesn't match.
  images="$(get Deployment "chain-${slot}" \
    '[.spec.template.spec.initContainers[].image, .spec.template.spec.containers[].image] | join(" ")')"
  for image in $images; do
    if [[ "$image" != */* ]]; then
      echo "ERROR Deployment chain-${slot}: image '${image}' was not set by k8s/kustomization.yaml"
      errors=$((errors + 1))
    fi
  done

  # Live and releasing slots run 3 chains; retired ones 0. Anything else
  # weakens the guarantee (1 or 2) or wastes nodes.
  replicas="$(get Deployment "chain-${slot}" '.spec.replicas')"
  if [[ "$replicas" != "0" && "$replicas" != "3" ]]; then
    echo "ERROR Deployment chain-${slot}: replicas is ${replicas}, expected 0 or 3"
    errors=$((errors + 1))
  else
    echo "ok    Deployment chain-${slot}: replicas ${replicas}"
  fi
done

live="$(get Service chain-active '.spec.selector.slot')"
if [[ "$live" != "blue" && "$live" != "green" ]]; then
  echo "ERROR Service chain-active: slot is '${live}', expected blue or green"
  errors=$((errors + 1))
else
  echo "ok    Service chain-active: live slot ${live}"
fi

# The smoke test must test the slot that traffic is about to move to.
expect "Job chain-smoke-test: TARGET_SLOT = live slot" \
  "$(get Job chain-smoke-test '.spec.template.spec.containers[0].env[] | select(.name == "TARGET_SLOT") | .value')" "$live"

# Argo CD ordering: slots first, then the test, then the switch.
expect "Service chain-active: sync wave" \
  "$(get Service chain-active '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" "2"
expect "Job chain-smoke-test: sync wave" \
  "$(get Job chain-smoke-test '.metadata.annotations["argocd.argoproj.io/sync-wave"]')" "1"

if (( errors > 0 )); then
  echo "${errors} problem(s) found in ${FILE}"
  exit 1
fi
echo "All checks passed for ${FILE}"
