# CLAUDE.md

Context for Claude Code: the requirements, the decisions and why they were
made, and what hasn't been verified yet.

## Goal

Test, in a real Kubernetes cluster, a blue-green deployment of a chain of
three Spring Boot services (service-a -> service-b -> service-c) where:

- each service needs a long time after start before it can serve requests
  (it gathers and processes data first; simulated as 2 minutes, see below);
- the services must run on the same node to work as a chain;
- normally 3 chains run; never fewer than 2 per service, including during
  Kubernetes node upgrades (nodes drained, upgraded, brought back);
- releases are blue-green, with a rolling-update style safety net.

## Decisions (and why)

- **Argo CD only, no Argo Rollouts.** The user chose fewer components and
  fixed, explicit blue/green slots in Git. Do not reintroduce Argo Rollouts.
- **The whole chain runs in ONE pod** (service-c and service-b as native
  sidecars, service-a as the main container). With separate pods per service,
  per-service PDBs allowed partial-chain evictions (only 1 chain left serving)
  and replacement pods could get stuck Pending behind a cordoned anchor node.
  One pod = one chain = one PDB fixes both.
- **Two fixed slots**, `chain-blue` and `chain-green`, generated from one
  generic slot (`k8s/slot`). `chain-active` is the production Service; the
  switch is the `slot` value in `k8s/active-service.yaml`.
- **One environment, no test/prod split.** This is a proof of concept for
  the blue-green switch only; a second environment added a dimension that
  made the layout harder to follow without testing anything new. `k8s/` is
  deployed as is (namespace `chain`, Argo CD Application `chain`); the
  resources are sized for the dummy services on a kind cluster.
- **Simulated load is 2 minutes** (`chain.warmup.duration`, timeout 5 min;
  app default and `k8s/slot/deployment.yaml`), lowered from 10 on 2026-12-13
  so test rounds are quick. The user asked for no references to the original
  10 minutes in the repo. `progressDeadlineSeconds` is 600 to match; it must
  stay above JVM start + warm-up timeout + minReadySeconds, which
  `scripts/check-manifests.sh` checks.
- **Argo CD sync waves**: slots (0) -> smoke test hook Job (1) ->
  `chain-active` (2). Argo CD waits for each wave to be Healthy, so traffic
  moves only after the new slot has loaded and passed the smoke test.
- **PDB per slot, `maxUnavailable: 1`, `unhealthyPodEvictionPolicy: AlwaysAllow`.**
  With 3 replicas this guarantees >= 2 Ready chains during drains.
- **Startup probes check liveness (web server up), not readiness.** This lets
  the sidecars start in order without serialising the loads. A hung
  load is caught in the app instead (`DataWarmup`, `chain.warmup.timeout`).
- **No `karpenter.sh/do-not-disrupt` annotations**: they block node upgrades.
- **Each container has its own ports** (a 8080/8081, b 8090/8091,
  c 8100/8101) because they share the pod network; calls go via localhost.
- **Deploy = Git commit** by `scripts/slot.sh` (run by the Deploy workflow);
  the workflow never talks to the cluster. It doesn't wait for Argo CD either
  (the kind cluster isn't reachable from GitHub), so `argocd-wait.sh` was
  removed; follow the sync in the Argo CD UI.

## Conventions

- Every setting in manifests, config and scripts has a comment explaining WHY
  it has its value. Keep that up when changing things.
- Scripts: bash with `set -euo pipefail`, must pass shellcheck; workflows must
  pass actionlint.
- `yq` means mikefarah yq v4 (scripts refuse the Python yq).

## Verified so far (2026-12-13)

- `cd apps && mvn -B verify` passes (Spring Boot 4.2.0, Temurin 25.0.5.1).
  The three services were run locally on that build: liveness UP before the
  load, readiness only after it, a -> b -> c answers with every `loadedAt`
  set; FAIL and HANG modes make the JVM exit 1. (`/api/chain` also answers
  during the load, with `loadedAt: null`; in Kubernetes readiness keeps
  traffic away until then.)
- `kustomize build k8s` passes `scripts/check-manifests.sh` and
  `kubeconform -strict`, and the cluster accepted every resource and created
  every pod (see below). If you change the pod spec without a cluster, also
  dry-run a Pod built from each Deployment template: some pod-spec errors
  are only rejected when the ReplicaSet creates pods.
- `scripts/slot.sh` release/switch/rollback/retire was run against a
  throwaway Git repo (again after the test/prod merge): correct values,
  minimal diffs, refuses to switch to a retired slot. It edits the
  manifests with yq, not `kustomize edit`, because kustomize edit rewrites
  the whole file and scrambles the comments.
- shellcheck 0.12 and actionlint 1.7 pass. Tool and action versions were
  bumped to the latest releases (kustomize 5.8.3, kubeconform 0.8.0,
  checkout v7, setup-java v6, buildx/login v4).

## Verified on the kind cluster (2026-12-13)

kind v0.33.0, Kubernetes 1.37, Argo CD 3.6.6, `local/setup.sh`. CI and the
Deploy workflow run on GitHub; the images (`ghcr.io/josteitv/*`) are public,
the repo is private: Argo CD reads it with a fine-grained read-only token
(`GIT_TOKEN` to `local/setup.sh app`). Version `main-1f155fe` throughout.

- **First release** (Deploy `release`): Argo CD ran wave 0 (3 green pods,
  one per zone), the smoke test, then created `chain-active`. Took ~7.5 min,
  not ~4: on fresh nodes each 138 MB image is pulled only after the
  previous container has started, so the loads only partly overlap. That
  is within the 10-min progress deadline but with only ~2.5 min to spare;
  raise it if first starts on fresh nodes hit it.
- **Blue-green release** green -> blue with a monitor calling
  `chain-active` every second: 444 requests, 0 failed; the switch took ~1 s
  (last green answer 10:31:31, first blue 10:31:32 UTC).
- **Rollback** blue -> green: 21 s from Argo CD refresh to switch (mostly
  the smoke test; no load), 0 failed.
- **Retire** blue: scaled to 0.
- **Node upgrade** (`local/test-node-upgrade.sh`, all 7 chain nodes drained
  in turn): PASSED in 8 min, lowest Ready chains 2, 475 requests, 0 failed.
  3 evictions, each replacement Ready in ~2.7 min, landing one per zone.
- Argo CD polls Git every ~3 min; annotate the Application with
  `argocd.argoproj.io/refresh=normal` (or click Refresh) to sync at once.

## Not verified yet

- The failure cases in `docs/testing.md` section 4 (load fails, load hangs,
  smoke test fails): the switch must NOT happen.

## Next steps

1. Run the failure cases (`docs/testing.md` section 4) on the kind cluster.
