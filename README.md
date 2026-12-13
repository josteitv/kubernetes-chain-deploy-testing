# Service chain: blue-green with Argo CD, Kustomize and GitHub Actions

Three Spring Boot services (service-a -> service-b -> service-c) that each need
a while to load data before they can serve requests (simulated: 2 minutes). They run together in
one pod, and two fixed slots (blue and green) are switched through Git.
This repository contains dummy versions of the services, the Kubernetes
manifests, the CI/CD pipeline and a local test cluster.

Requirements this setup meets:

- 3 chains normally; never fewer than 2 Ready chains during voluntary
  disruptions such as node upgrades (PDB per slot, one chain per pod).
- Node upgrades without downtime, paced by the PDB (docs/node-upgrades.md).
- Blue-green releases: production traffic only moves after the new slot has
  finished loading and passed a smoke test. The old slot stays warm for an
  instant rollback until you retire it.

## Pipeline

```
push / tag ──► CI ──► images in GHCR (service-a/b/c, chain-smoke-test)
                         │
Deploy workflow (manual) ┘──► scripts/slot.sh ──► commit to k8s/
                                                        │
                                   Argo CD (auto-sync) ◄┘
                                   wave 0: slots (wait ~4 min until Healthy)
                                   wave 1: smoke test Job against the target slot
                                   wave 2: chain-active switched
```

| Workflow | Trigger | Does |
|---|---|---|
| `ci.yml` | PR, push to main, tag `v*` | `mvn verify`, builds images; pushes `main-<sha>` or `<version>` tags |
| `validate-manifests.yml` | PR/push touching `k8s/` | kustomize build, kubeconform, `check-manifests.sh` |
| `deploy.yml` | manual | `release` / `deploy` / `switch` / `rollback` / `retire` / `status` |

## Getting started

See **docs/testing.md**: one-time setup, first release, and test cases for
blue-green, rollback, failures and node upgrades.

## Files

| Path | Purpose |
|---|---|
| `apps/` | Maven build: `chain-common` (simulated 2-min load with deadline, health settings), `service-a/b/c`, one `Dockerfile` |
| `smoke-test/` | Smoke test image used by the Argo CD hook |
| `k8s/slot/` | Generic chain Deployment (one pod = a, b, c), PDB and Service |
| `k8s/blue/`, `k8s/green/` | The two slots made from it: name suffix, `slot` label, image names |
| `k8s/kustomization.yaml` | What Argo CD deploys: both slots, images and replicas per slot |
| `k8s/active-service.yaml` | `chain-active` (sync wave 2); its `slot` selector is the traffic switch |
| `k8s/smoke-test-job.yaml` | Smoke test hook (wave 1) against the target slot |
| `argocd/application.yaml` | Argo CD Application with automated sync |
| `.github/workflows/` | CI, manifest validation, Deploy |
| `scripts/slot.sh` | The blue-green operations as Git commits |
| `scripts/check-manifests.sh` | Checks the blue/green wiring of the rendered manifests |
| `local/` | kind cluster with a tainted 7-node chain pool over 3 zones, setup, node-upgrade test |
| `docs/node-upgrades.md` | Runbook for Kubernetes node upgrades |
| `docs/testing.md` | Test guide |

## Running a service locally

```bash
cd apps && mvn -B verify
CHAIN_WARMUP_DURATION=20s java -jar service-c/target/service-c.jar &
CHAIN_WARMUP_DURATION=20s java -jar service-b/target/service-b.jar &
CHAIN_WARMUP_DURATION=20s java -jar service-a/target/service-a.jar &
curl -s localhost:8081/actuator/health/readiness   # 503 while loading, then 200
curl -s localhost:8080/api/chain
```

## Versions

- Kubernetes 1.30+ (native sidecars, preStop `sleep` action,
  `unhealthyPodEvictionPolicy`); 1.33+ recommended.
- Java 25, Spring Boot 4.2 (latest release, set in `apps/pom.xml`).
- Kustomize 5.x (also in Argo CD); `yq` v4 (mikefarah) and `kustomize` for the scripts.
