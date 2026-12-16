#!/usr/bin/env bash
# Installs kube-prometheus-stack, the demo app and dashboards into the current kubectl context.
#   ./scripts/install-monitoring.sh            # real K3s host
#   PROFILE=k3d ./scripts/install-monitoring.sh  # local or CI k3d cluster

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../versions.env
source "$REPO_ROOT/versions.env"

NAMESPACE=monitoring
RELEASE=kps

values=(-f "$REPO_ROOT/helm/kube-prometheus-stack-values.yaml")
if [[ "${PROFILE:-}" == "k3d" ]]; then
  values+=(-f "$REPO_ROOT/helm/values-k3d.yaml")
fi

version_args=()
if [[ -n "${KPS_CHART_VERSION:-}" ]]; then
  version_args=(--version "$KPS_CHART_VERSION")
fi

echo "==> Namespace (node-exporter needs host access, so this namespace is 'privileged')"
kubectl apply -f - <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: ${NAMESPACE}
  labels:
    pod-security.kubernetes.io/enforce: privileged
    pod-security.kubernetes.io/warn: baseline
YAML

echo "==> Grafana admin secret (random password, created once)"
if ! kubectl -n "$NAMESPACE" get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n "$NAMESPACE" create secret generic grafana-admin \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$(openssl rand -base64 24 | tr -d '\n')"
fi

echo "==> kube-prometheus-stack ${KPS_CHART_VERSION:-(latest)}"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
helm upgrade --install "$RELEASE" prometheus-community/kube-prometheus-stack \
  --namespace "$NAMESPACE" \
  "${version_args[@]}" \
  "${values[@]}" \
  --wait --timeout 15m
helm list -n "$NAMESPACE"

echo "==> Demo app, alert rules and dashboards"
kubectl apply -k "$REPO_ROOT/manifests/demo-app"
kubectl apply -f "$REPO_ROOT/dashboards/"
kubectl -n demo rollout status deployment/demo-app --timeout=180s

cat <<MSG

Done. Open the UIs with:
  make grafana      → http://localhost:3000  (user admin; password: make grafana-password)
  make prometheus   → http://localhost:9090
  make alertmanager → http://localhost:9093
MSG
