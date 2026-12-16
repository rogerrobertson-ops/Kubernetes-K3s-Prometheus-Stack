#!/usr/bin/env bash
# Installs a hardened single-server K3s on a Linux host (Ubuntu, Debian, RHEL family, Raspberry Pi OS).
# Run as root on the host:   sudo ./scripts/install-k3s.sh
# For a throwaway cluster on a laptop or in CI, use scripts/create-local-cluster.sh instead.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../versions.env
source "$REPO_ROOT/versions.env"

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo $0" >&2
  exit 1
fi

echo "==> Kernel parameters for protect-kernel-defaults"
install -m 0644 "$REPO_ROOT/k3s/sysctl-90-kubelet.conf" /etc/sysctl.d/90-kubelet.conf
sysctl --system >/dev/null

echo "==> K3s configuration and audit policy"
install -d -m 0755 /etc/rancher/k3s
install -m 0600 "$REPO_ROOT/k3s/config.yaml" /etc/rancher/k3s/config.yaml
install -d -m 0700 /var/lib/rancher/k3s/server/logs
install -m 0600 "$REPO_ROOT/k3s/audit-policy.yaml" /var/lib/rancher/k3s/server/audit-policy.yaml

echo "==> Installing K3s ${K3S_VERSION:-from the stable channel}"
installer=$(mktemp)
curl -sfL https://get.k3s.io -o "$installer"
if [[ -n "${K3S_VERSION:-}" ]]; then
  INSTALL_K3S_VERSION="$K3S_VERSION" sh "$installer"
else
  INSTALL_K3S_CHANNEL=stable sh "$installer"
fi
rm -f "$installer"

echo "==> Waiting for the node"
until k3s kubectl get nodes >/dev/null 2>&1; do sleep 2; done
k3s kubectl wait --for=condition=Ready node --all --timeout=180s

cat <<MSG

K3s is running.
  kubeconfig: /etc/rancher/k3s/k3s.yaml (root only)
  Use it as a regular user:
    mkdir -p ~/.kube && sudo cat /etc/rancher/k3s/k3s.yaml > ~/.kube/config && chmod 600 ~/.kube/config
  Next: ./scripts/install-monitoring.sh
MSG
