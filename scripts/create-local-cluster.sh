#!/usr/bin/env bash
# Creates a disposable K3s cluster in Docker with k3d: one server, two agents.
# Used for local development and by CI. Needs Docker and k3d (https://k3d.io).

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../versions.env
source "$REPO_ROOT/versions.env"
CLUSTER="${CLUSTER_NAME:-monitoring-lab}"

image_args=()
if [[ -n "${K3S_VERSION:-}" ]]; then
  # k3s image tags use '-' where releases use '+', e.g. v1.33.1-k3s1
  image_args=(--image "rancher/k3s:${K3S_VERSION//+/-}")
fi

if k3d cluster list "$CLUSTER" >/dev/null 2>&1; then
  echo "Cluster $CLUSTER already exists"
else
  k3d cluster create "$CLUSTER" \
    "${image_args[@]}" \
    --servers 1 --agents 2 \
    --k3s-arg "--secrets-encryption@server:0" \
    --wait --timeout 180s
fi

kubectl config use-context "k3d-$CLUSTER" >/dev/null
kubectl wait --for=condition=Ready node --all --timeout=180s
kubectl get nodes -o wide
