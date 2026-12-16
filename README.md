# Kubernetes K3s Prometheus Stack

[![CI](https://github.com/rogerrobertson-ops/Kubernetes-K3s-Prometheus-Stack/actions/workflows/ci.yml/badge.svg)](https://github.com/rogerrobertson-ops/Kubernetes-K3s-Prometheus-Stack/actions/workflows/ci.yml)

Production-style monitoring for a lightweight **K3s** Kubernetes cluster: Prometheus, Alertmanager and
Grafana through **kube-prometheus-stack**, tuned for how K3s actually works, with a hardened K3s install,
a sample workload monitored the Prometheus Operator way, and an end-to-end check that runs on a real
K3s cluster in CI.

It suits edge sites, labs, small VMs and Raspberry Pi clusters: places where full Kubernetes is too heavy
but you still want proper metrics, alerting and dashboards.

```mermaid
flowchart LR
    subgraph demo["namespace: demo (restricted)"]
        TG[traffic-generator] --> APP[demo-app ×2]
    end
    subgraph monitoring["namespace: monitoring"]
        OP[Prometheus Operator] -. ServiceMonitor / PrometheusRule .-> P[Prometheus]
        P --> AM[Alertmanager]
        G[Grafana] --> P
        KSM[kube-state-metrics] --> P
        NE[node-exporter] --> P
    end
    P -- scrapes /metrics --> APP
    P -- scrapes --> K[K3s: API server, kubelet, cAdvisor, CoreDNS]
```

## What's in it

| Part | What it does |
|------|--------------|
| `k3s/` | Hardened K3s server config: Secrets encrypted at rest, API audit logging with a sensible policy, root-only kubeconfig, `protect-kernel-defaults`, kubelet read-only port off |
| `helm/` | kube-prometheus-stack values for K3s, plus a small overlay for k3d (laptop and CI) |
| `manifests/demo-app/` | A metrics-exposing app with a ServiceMonitor, recording and alerting rules, a default-deny NetworkPolicy, `restricted` Pod Security, and a traffic generator |
| `dashboards/` | A Grafana RED dashboard (rate, errors, availability) loaded automatically from a ConfigMap |
| `scripts/` | Install K3s on a host, create a k3d cluster, install the stack, verify it end to end |

## Quick start (local, in Docker)

Needs Docker, [k3d](https://k3d.io), `kubectl` and `helm`.

```bash
make up            # create a K3s cluster (1 server, 2 agents), install everything, verify
make grafana       # http://localhost:3000, user admin
make grafana-password
make prometheus    # http://localhost:9090
make clean         # delete the cluster
```

## On a real host

On a Linux VM, server or Raspberry Pi (as root):

```bash
sudo ./scripts/install-k3s.sh                 # hardened K3s
mkdir -p ~/.kube && sudo cat /etc/rancher/k3s/k3s.yaml > ~/.kube/config && chmod 600 ~/.kube/config
make install PROFILE=host                     # monitoring stack with persistent storage
make verify
```

## K3s-specific choices

**Embedded control plane.** K3s runs the API server, controller-manager, scheduler and kube-proxy in a
single process and stores state in an embedded datastore, not a separate etcd. kube-prometheus-stack
expects those as separate scrape targets, so out of the box they show as permanently **down** and their
alerts fire constantly. The values switch off those scrapes and their rule groups. Control-plane health is
still covered through the API server and kubelet metrics.

**Storage.** Prometheus, Alertmanager and Grafana use K3s's built-in `local-path` provisioner. Data
survives pod restarts on the same node; for multi-node durability, use Longhorn or an external store.

**k3d.** In k3d the "nodes" are Docker containers whose root filesystem isn't a shared mount, so
node-exporter's host root mount is switched off there (`helm/values-k3d.yaml`).

## Monitoring your own apps

Give your Service a named metrics port and add a ServiceMonitor; Prometheus picks it up from any namespace:

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: my-app
  namespace: my-team
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: my-app
  endpoints:
    - port: metrics
      interval: 30s
```

Alert rules go in a `PrometheusRule` the same way (see `manifests/demo-app/prometheusrule.yaml`), and
dashboards in any ConfigMap labelled `grafana_dashboard: "1"`. If the app's namespace uses a default-deny
NetworkPolicy, allow ingress from Prometheus pods in `monitoring`, as `manifests/demo-app/network-policy.yaml` does.

## Alerts

The chart's standard Kubernetes alerts are active, minus the ones that don't apply to K3s. The demo adds:

| Alert | Severity | Fires when |
|-------|----------|------------|
| `DemoAppDown` | critical | no healthy instance has been scraped for 2 minutes |
| `DemoAppDegraded` | warning | fewer than 2 instances are up for 5 minutes |
| `DemoAppHighErrorRate` | warning | more than 5% of requests return 5xx for 10 minutes |

Alertmanager routes `warning` and `critical` alerts to the `team` receiver. Add Slack, PagerDuty or email
there in `helm/kube-prometheus-stack-values.yaml`.

## Security

- Grafana's admin password is random and stored in a Kubernetes Secret, never in values or git
- Anonymous access and sign-up are off in Grafana
- The demo namespace enforces the **restricted** Pod Security Standard: non-root, no privilege escalation,
  read-only root filesystem, all capabilities dropped, seccomp
- A default-deny NetworkPolicy, so only the traffic generator and Prometheus can reach the app
- K3s hardening: Secrets encryption, audit logging, root-only kubeconfig, protected kernel defaults
- Only `monitoring` runs privileged pods (node-exporter needs host access)

## How it's tested

Every pull request runs [CI](.github/workflows/ci.yml):

1. **Lint:** yamllint, shellcheck, kubeconform against Kubernetes and CRD schemas, and a full render of
   the chart with these values
2. **End to end on K3s:** creates a 3-node K3s cluster with k3d, installs everything, then
   `scripts/verify.sh` checks that:
   - every pod is ready
   - **every** scrape target is up, which proves the K3s tuning
   - both demo instances are scraped, which proves the ServiceMonitor and NetworkPolicy
   - the demo rules are loaded and the recording rules produce data from live traffic
   - the Watchdog alert reaches Alertmanager and no critical alerts are firing
   - Grafana's datasource is healthy and the dashboard was loaded

## Versions

Chart and K3s versions are pinned in [`versions.env`](versions.env); CI tests exactly those.

## License

[MIT](LICENSE)
