#!/usr/bin/env bash
# Checks that the monitoring stack works end to end in the current kubectl context:
# pods ready, every scrape target up, demo rules loaded and producing data, alerts reaching
# Alertmanager, and Grafana serving the dashboards with a healthy datasource.

set -euo pipefail

NS=monitoring
pids=()
cleanup() { for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "  ✓ $*"; }

# retry <seconds> <command...>: run until it succeeds or time runs out
retry() {
  local deadline=$((SECONDS + $1)); shift
  until "$@"; do
    [[ $SECONDS -ge $deadline ]] && return 1
    sleep 5
  done
}

forward() {
  kubectl -n "$NS" port-forward "svc/$1" "$2" >/dev/null 2>&1 &
  pids+=($!)
}

echo "== Pods"
kubectl -n "$NS" wait --for=condition=Ready pod --all --field-selector=status.phase!=Succeeded --timeout=300s >/dev/null
pass "all monitoring pods ready"
kubectl -n demo wait --for=condition=Ready pod --all --timeout=180s >/dev/null
pass "demo pods ready"

forward kps-prometheus 19090:9090
forward kps-alertmanager 19093:9093
forward kps-grafana 13000:80
retry 60 curl -fs -o /dev/null http://localhost:19090/-/ready || fail "Prometheus not reachable"
retry 60 curl -fs -o /dev/null http://localhost:19093/-/ready || fail "Alertmanager not reachable"
retry 60 curl -fs -o /dev/null http://localhost:13000/api/health || fail "Grafana not reachable"

query() { curl -fsG http://localhost:19090/api/v1/query --data-urlencode "query=$1"; }
scalar() { query "$1" | jq -r '.data.result[0].value[1] // "0"'; }

echo "== Scrape targets"
demo_up() { [[ "$(scalar 'sum(up{job="demo-app"})')" == "2" ]]; }
retry 180 demo_up || fail "expected 2 demo-app instances up, got $(scalar 'sum(up{job="demo-app"})')"
pass "both demo-app instances scraped (ServiceMonitor and NetworkPolicy work)"

unhealthy() {
  curl -fs 'http://localhost:19090/api/v1/targets?state=active' \
    | jq -r '.data.activeTargets[] | select(.health != "up") | "\(.labels.job) \(.scrapeUrl) \(.health) \(.lastError)"'
}
all_up() { [[ -z "$(unhealthy)" ]]; }
if ! retry 120 all_up; then
  unhealthy
  fail "some scrape targets are not up"
fi
jobs=$(curl -fs 'http://localhost:19090/api/v1/targets?state=active' | jq -r '[.data.activeTargets[].labels.job] | unique | join(", ")')
pass "every target up: $jobs"

echo "== Rules"
groups=$(curl -fs http://localhost:19090/api/v1/rules | jq -r '.data.groups[].name')
grep -qx 'demo-app.alerts' <<< "$groups" || fail "demo-app.alerts rule group not loaded"
grep -qx 'demo-app.recording' <<< "$groups" || fail "demo-app.recording rule group not loaded"
pass "demo-app rule groups loaded ($(wc -l <<< "$groups") groups in total)"
recording() { [[ "$(query 'job_code:http_requests:rate5m' | jq '.data.result | length')" -gt 0 ]]; }
retry 180 recording || fail "recording rule job_code:http_requests:rate5m has no data"
pass "recording rules producing data from live traffic"

echo "== Alerting"
watchdog_in_am() {
  [[ "$(curl -fs http://localhost:19093/api/v2/alerts | jq '[.[] | select(.labels.alertname == "Watchdog")] | length')" -ge 1 ]]
}
retry 180 watchdog_in_am || fail "Watchdog alert never reached Alertmanager"
pass "Watchdog alert delivered to Alertmanager"
critical=$(query 'ALERTS{alertstate="firing", severity="critical"}' | jq -r '.data.result[].metric.alertname')
[[ -z "$critical" ]] || fail "critical alerts firing: $critical"
pass "no critical alerts firing"

echo "== Grafana"
password=$(kubectl -n "$NS" get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)
auth=(-u "admin:${password}")
uid=$(curl -fs "${auth[@]}" http://localhost:13000/api/datasources | jq -r '.[] | select(.type == "prometheus") | .uid' | head -n1)
[[ -n "$uid" ]] || fail "no Prometheus datasource in Grafana"
status=$(curl -fs "${auth[@]}" "http://localhost:13000/api/datasources/uid/${uid}/health" | jq -r .status)
[[ "$status" == "OK" ]] || fail "Prometheus datasource health: $status"
pass "Prometheus datasource healthy"
dashboard() { [[ "$(curl -fs "${auth[@]}" 'http://localhost:13000/api/search?query=Demo%20App' | jq length)" -ge 1 ]]; }
retry 90 dashboard || fail "Demo App dashboard not loaded by the sidecar"
count=$(curl -fs "${auth[@]}" 'http://localhost:13000/api/search?type=dash-db' | jq length)
pass "Demo App dashboard loaded ($count dashboards in total)"

echo
echo "All checks passed"
