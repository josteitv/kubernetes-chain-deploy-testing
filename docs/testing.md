# Test guide

How to test the blue-green setup end to end: first a release, then the
failure cases, then a node upgrade. Works on the local kind cluster
(`local/`) or on any test cluster that has a `pool=chain` node pool.

The dummy services behave like the real ones as far as Kubernetes can tell:
each spends 2 minutes "loading data" (readiness 503) before it serves
`/api/chain`. One call to service-a returns the whole chain:

```json
{ "service": "service-a", "version": "main-3f2a1c9", "pod": "chain-green-6c9d7-x2k4p", "loadedAt": "...",
  "downstream": { "service": "service-b", ...,
    "downstream": { "service": "service-c", ..., "downstream": null } } }
```

`pod` shows which chain answered and `version` which release.

## 0. One-time setup

1. Push this repository to GitHub.
2. Set `repoURL` in `argocd/application.yaml` to your repository (already
   done for josteitv/kubernetes-chain-deploy-testing; `local/setup.sh app`
   sets it from `REPO_URL` for the local cluster).
3. Optional repository secrets: see the header of
   `.github/workflows/deploy.yml`.
4. Push to `main`. The **CI** workflow builds and publishes the images; its
   summary shows the version, e.g. `main-3f2a1c9`.
5. Make the four GHCR packages public (package settings), or pass
   `GHCR_USER`/`GHCR_TOKEN` to `local/setup.sh`, which creates a pull secret.
6. Local cluster (needs kind, kubectl, Docker with ~12 GB memory):

   ```bash
   local/setup.sh cluster
   ```

## 1. First release

Both slots start at 0 chains and nothing is live yet, so create the Argo CD
Application only after the first release commit. (Before that, its sync would
fail: the smoke test has no slot to test.)

1. Actions, **Deploy**: action `release`, version from the CI summary. The workflow commits: green gets the version and 3 chains,
   chain-active points to green.
2. Create the Application:

   ```bash
   REPO_URL=https://github.com/<owner>/<repo>.git local/setup.sh app
   ```

3. Watch (Argo CD UI, or):

   ```bash
   kubectl -n chain get pods -l app=chain -o wide -w
   kubectl -n chain logs deploy/chain-green -c service-c -f   # "Loading data: 60s of 120s"
   ```

   **Expect:** 3 pods spread over 3 nodes and 3 zones, each `0/3` Ready for
   ~3-4 min (JVM start, 2-min load, 30 s `minReadySeconds`), then `3/3`. Then the `chain-smoke-test` Job runs, and only
   after it succeeds is `chain-active` created.

4. Call the chain:

   ```bash
   kubectl -n chain run curl --rm -it --image=curlimages/curl:8.11.1 --restart=Never -- \
     curl -s http://chain-active:8080/api/chain
   ```

## 2. Blue-green release

1. Change something (e.g. a log message), push, wait for CI, note the version.
2. **Deploy**: `release`, new version.
3. **Expect:**
   - Blue starts (3 new pods); green keeps serving the whole time.
     Keep calling `chain-active` (or run the monitor from
     `local/test-node-upgrade.sh` by hand): every answer has the OLD version
     until the switch.
   - After ~3-4 min: smoke test against `chain-blue`, then `chain-active`
     switches. Answers now show the NEW version, from blue pods.
   - Green still runs (warm standby).

## 3. Rollback and retire

- **Deploy** `rollback`: traffic goes back to green within the time of an
  Argo CD sync plus the smoke test (no new load), because green still runs.
- **Deploy** `release` again, then `retire`: the old slot goes to 0 chains.
  After a retire, `rollback` is refused (the script checks that the target
  slot runs 3 chains).

## 4. Failure cases: the switch must not happen

For each case, make the idle slot fail and run **Deploy** `release`. Add a
patch to `k8s/kustomization.yaml` that targets only the idle
slot (here green), commit it, then release:

```yaml
patches:
  - target: { kind: Deployment, name: chain-green }
    patch: |-
      - op: add
        path: /spec/template/spec/containers/0/env/-
        value: { name: CHAIN_WARMUP_MODE, value: FAIL }   # or HANG
```

| Case | How | Expect |
|---|---|---|
| Load fails | `CHAIN_WARMUP_MODE=FAIL` on service-a | After ~1 min (halfway through the load) service-a exits and restarts (CrashLoopBackOff). The slot never becomes Healthy; after the 10-min progress deadline the Deployment is Degraded, the Argo CD sync fails, chain-active is **not** switched. |
| Load hangs | `CHAIN_WARMUP_MODE=HANG` | After the 5-min warm-up timeout the container exits and restarts; otherwise as above. |
| Smoke test fails | Instead of the patch above, patch the Job (`target: { kind: Job, name: chain-smoke-test }`) to add the env var `SMOKE_TEST_URL=http://chain-green:8080/does-not-exist` | The slot becomes Healthy, the Job fails, the sync stops before wave 2, traffic stays. |
| Image missing | Release a version that CI never built | The Deploy workflow refuses before committing. |

Afterwards remove the patch and release a good version.

The live slot must answer normally through all of these.

## 5. Node upgrade

With a release live (3 chains) and the old slot retired:

```bash
local/test-node-upgrade.sh
```

It drains every chain node in turn, like an upgrade, while a monitor pod
calls `chain-active` every second and a sampler records the Ready chains.

**Expect:** `PASSED`, lowest Ready chains = 2, 0 failed requests. A drain of a
node with a live chain takes ~3-4 min, because the PDB blocks the next
eviction until the replacement has loaded. Total ~15 min.

Also worth trying by hand:

- **PDB blocks:** drain two nodes with live chains in parallel
  (`kubectl drain <node> --timeout=2m` in two terminals). The second one
  reports "Cannot evict pod as it would violate the pod's disruption budget"
  and keeps retrying until the first replacement is Ready.
- **No spare node:** cordon all but 3 chain nodes, then drain one with a live
  chain. The replacement stays Pending and the slot stays at 2 chains: this is
  why the pool needs a spare node.
- **Upgrade during a release:** both slots keep at least 2 chains each, but
  everything takes longer; see docs/node-upgrades.md.
