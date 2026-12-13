#!/usr/bin/env bash
# Sets up a local test cluster: kind cluster, Argo CD, and the Argo CD
# Application for the chain (argocd/application.yaml, deploys k8s/).
#
# Usage:
#   local/setup.sh cluster   create the kind cluster and install Argo CD
#   local/setup.sh app       create the Argo CD Application (after the first
#                            release commit, see docs/testing.md)
#   local/setup.sh delete    delete the kind cluster
#
# Environment:
#   REPO_URL      your GitHub repository, e.g. https://github.com/my-org/chain-deploy.git (for "app")
#   GIT_TOKEN     optional: token with read access, if the repository is private
#   GHCR_USER     optional: GitHub user name   } pull secret for private
#   GHCR_TOKEN    optional: token with read:packages } GHCR images
#
# Requires: kind, kubectl, docker.
set -euo pipefail

CLUSTER=chain
NS=chain   # must match namespace: in k8s/kustomization.yaml
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

cluster() {
  # Here-string, not a pipe: with pipefail, `grep -q` quitting early could
  # make the pipe fail even when the cluster exists.
  if grep -qx "$CLUSTER" <<< "$(kind get clusters)"; then
    echo "kind cluster '$CLUSTER' already exists"
  else
    kind create cluster --config "$ROOT/local/kind-config.yaml"
  fi
  kubectl config use-context "kind-${CLUSTER}"

  echo "Kubernetes version (needs 1.30+):"
  kubectl version | grep Server

  # Argo CD. Server-side apply: its CRDs are too large for client-side apply.
  kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -n argocd --server-side --force-conflicts \
    -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
  echo "Waiting for Argo CD ..."
  kubectl -n argocd wait deploy --all --for=condition=Available --timeout=10m
  kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=10m

  # Namespace for the chain, created here so the pull secret can go in first.
  kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -

  if [[ -n "${GHCR_USER:-}" && -n "${GHCR_TOKEN:-}" ]]; then
    # Matches imagePullSecrets in the chain Deployment and the smoke test Job.
    kubectl -n "$NS" create secret docker-registry ghcr-pull \
      --docker-server=ghcr.io --docker-username="$GHCR_USER" --docker-password="$GHCR_TOKEN" \
      --dry-run=client -o yaml | kubectl apply -f -
    echo "Created pull secret ghcr-pull in $NS"
  else
    echo "No GHCR_USER/GHCR_TOKEN: images must be public (package settings on GitHub)"
  fi

  cat <<EOF

Argo CD is running. UI:
  kubectl -n argocd port-forward svc/argocd-server 8443:443
  open https://localhost:8443  (user: admin, password below)
  $(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)

Next: build images (push to main), run the Deploy workflow (release),
then: REPO_URL=... local/setup.sh app
EOF
}

app() {
  : "${REPO_URL:?Set REPO_URL to your GitHub repository URL}"

  if [[ -n "${GIT_TOKEN:-}" ]]; then
    # Argo CD picks up repository credentials from Secrets with this label.
    kubectl -n argocd apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: chain-deploy-repo
  labels:
    argocd.argoproj.io/secret-type: repository
stringData:
  type: git
  url: ${REPO_URL}
  username: git
  password: ${GIT_TOKEN}
EOF
  fi

  # The Application from the repo, with its repoURL set to REPO_URL. Replaces
  # whatever URL is committed, so a fork or an SSH URL works too.
  sed "s#^\( *repoURL:\).*#\1 ${REPO_URL}#" "$ROOT/argocd/application.yaml" \
    | kubectl apply -f -
  echo "Application chain created. Watch it: kubectl -n argocd get application chain -w"
}

case "${1:-}" in
  cluster) cluster ;;
  app) app ;;
  delete) kind delete cluster --name "$CLUSTER" ;;
  *) sed -n '2,19p' "$0"; exit 1 ;;
esac
