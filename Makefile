# Common tasks. Run `make help` for the list.
SHELL := /bin/bash
PROFILE ?= k3d
CLUSTER_NAME ?= monitoring-lab
export CLUSTER_NAME

.PHONY: help up cluster install verify grafana grafana-password prometheus alertmanager lint clean

help: ## Show this help
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F ':.*## ' '{printf "  %-18s %s\n", $$1, $$2}'

up: cluster install verify ## Create a local k3d cluster, install everything and verify it

cluster: ## Create a local K3s cluster in Docker (k3d)
	./scripts/create-local-cluster.sh

install: ## Install kube-prometheus-stack, demo app and dashboards (PROFILE=host on a real K3s node)
	PROFILE=$(PROFILE) ./scripts/install-monitoring.sh

verify: ## Check pods, scrape targets, rules, alerting and Grafana end to end
	./scripts/verify.sh

grafana: ## Open Grafana on http://localhost:3000
	kubectl -n monitoring port-forward svc/kps-grafana 3000:80

grafana-password: ## Print the Grafana admin password
	@kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo

prometheus: ## Open Prometheus on http://localhost:9090
	kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090

alertmanager: ## Open Alertmanager on http://localhost:9093
	kubectl -n monitoring port-forward svc/kps-alertmanager 9093:9093

lint: ## Lint YAML and shell scripts
	yamllint .
	shellcheck -x scripts/*.sh

clean: ## Delete the local k3d cluster
	k3d cluster delete $(CLUSTER_NAME)
