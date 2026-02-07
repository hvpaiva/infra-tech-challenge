TF_CLUSTER_DIR := terraform/environments/local/cluster
TF_STACK_DIR   := terraform/environments/local/stack
SCRIPTS        := scripts

.DEFAULT_GOAL := help

.PHONY: help preflight init init-cluster init-stack plan plan-cluster plan-stack apply apply-cluster apply-stack destroy destroy-stack destroy-cluster deploy fmt fmt-check validate lint test status credentials grafana prometheus frontend minio ports open clean smoke-test verify evidence

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-20s\033[0m %s\n", $$1, $$2}'

preflight: ## Check prerequisites (terraform, kind, docker, kubectl)
	@$(SCRIPTS)/preflight.sh

init-cluster: ## Init cluster stage
	@terraform -chdir=$(TF_CLUSTER_DIR) init

init-stack: ## Init stack stage
	@terraform -chdir=$(TF_STACK_DIR) init

init: init-cluster init-stack ## Init both stages

plan-cluster: ## Plan cluster stage
	@terraform -chdir=$(TF_CLUSTER_DIR) plan

plan-stack: ## Plan stack stage
	@terraform -chdir=$(TF_STACK_DIR) plan

plan: plan-cluster plan-stack ## Plan both stages

apply-cluster: ## Apply cluster stage (creates Kind cluster)
	@terraform -chdir=$(TF_CLUSTER_DIR) apply -auto-approve

apply-stack: ## Apply stack stage (deploys workloads)
	@terraform -chdir=$(TF_STACK_DIR) apply -auto-approve

apply: apply-cluster apply-stack ## Apply both stages (cluster then stack)

destroy-stack: ## Destroy stack stage (removes workloads)
	@printf "\033[1;33mThis will destroy ALL workloads (observability, demo, security, etc.).\033[0m\n"
	@printf "Continue? [y/N] " && read ans && [ $${ans:-N} = y ]
	@terraform -chdir=$(TF_STACK_DIR) destroy -auto-approve

destroy-cluster: ## Destroy cluster stage (deletes Kind cluster)
	@printf "\033[1;33mThis will DELETE the Kind cluster '$(shell cat $(TF_CLUSTER_DIR)/terraform.tfvars 2>/dev/null | grep cluster_name | cut -d'\"' -f2 || echo observability-lab)'.\033[0m\n"
	@printf "Continue? [y/N] " && read ans && [ $${ans:-N} = y ]
	@terraform -chdir=$(TF_CLUSTER_DIR) destroy -auto-approve

destroy: ## Destroy both stages (stack then cluster) — requires confirmation
	@printf "\033[1;31mThis will DESTROY the entire Observability Lab (all workloads + cluster).\033[0m\n"
	@printf "Continue? [y/N] " && read ans && [ $${ans:-N} = y ]
	@terraform -chdir=$(TF_STACK_DIR) destroy -auto-approve
	@terraform -chdir=$(TF_CLUSTER_DIR) destroy -auto-approve

deploy: preflight init apply ## Full deploy: preflight + init + apply (run 'make verify' after ~3min)
	@echo ""
	@echo "============================================"
	@echo "  Deploy concluído com sucesso!"
	@echo ""
	@echo "  Aguarde 2-3 minutos para o load generator"
	@echo "  produzir dados, depois execute:"
	@echo ""
	@echo "    make verify"
	@echo ""
	@echo "  Para acessar os serviços:"
	@echo ""
	@echo "    make credentials"
	@echo "============================================"

fmt: ## Format all Terraform files
	@terraform fmt -recursive terraform/

fmt-check: ## Check Terraform formatting (CI)
	@terraform fmt -check -recursive terraform/

validate: init ## Validate Terraform configuration
	@terraform -chdir=$(TF_CLUSTER_DIR) validate
	@terraform -chdir=$(TF_STACK_DIR) validate

lint: ## Run tflint on all modules
	@if command -v tflint &>/dev/null; then \
		LINT_EXIT=0; \
		for dir in terraform/modules/*/; do \
			echo "==> Linting $$dir"; \
			tflint --chdir="$$dir" || LINT_EXIT=1; \
		done; \
		echo "==> Linting $(TF_CLUSTER_DIR)"; \
		tflint --chdir="$(TF_CLUSTER_DIR)" || LINT_EXIT=1; \
		echo "==> Linting $(TF_STACK_DIR)"; \
		tflint --chdir="$(TF_STACK_DIR)" || LINT_EXIT=1; \
		exit $$LINT_EXIT; \
	else \
		echo "tflint not installed. Run: brew install tflint"; \
		exit 1; \
	fi

test: ## Run infrastructure validation (40+ checks)
	@$(SCRIPTS)/validate.sh

smoke-test: ## Run functional smoke tests (requires running cluster)
	@$(SCRIPTS)/smoke-test.sh

verify: test smoke-test ## Run all validations: test (40+ checks) + smoke-test (data flow)

evidence: ## Print full cluster evidence to terminal (validation, stack status, security, etc.)
	@$(SCRIPTS)/capture-evidence.sh

status: ## Show cluster and pod status
	@echo "=== Cluster ===" && \
	kubectl cluster-info 2>/dev/null || echo "Cluster not running" && \
	echo "" && \
	echo "=== Nodes ===" && \
	kubectl get nodes -o wide 2>/dev/null || true && \
	echo "" && \
	echo "=== Pods (all namespaces) ===" && \
	kubectl get pods -A --sort-by=.metadata.namespace 2>/dev/null || true

credentials: ## Show all service credentials and URLs
	@echo "============================================"
	@echo "  Service Credentials"
	@echo "============================================"
	@echo ""
	@echo "  Grafana    http://grafana.localhost"
	@printf "    User:     %s\n" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-user}' 2>/dev/null | base64 -d)"
	@printf "    Password: %s\n" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d)"
	@echo "    Dashboards:"
	@echo "      Cluster Health:       http://grafana.localhost/d/cluster-health"
	@echo "      Application Metrics:  http://grafana.localhost/d/application-metrics"
	@echo "      SLO Tracking:         http://grafana.localhost/d/slo-tracking"
	@echo "      Cost Overview:        http://grafana.localhost/d/cost-overview"
	@echo "      Linkerd Overview:     http://grafana.localhost/d/linkerd-overview"
	@echo "      Linkerd Per-Service:  http://grafana.localhost/d/linkerd-service"
	@echo ""
	@echo "  MinIO      http://minio.localhost"
	@printf "    User:     %s\n" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootUser}' 2>/dev/null | base64 -d)"
	@printf "    Password: %s\n" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootPassword}' 2>/dev/null | base64 -d)"
	@echo ""
	@echo "  Prometheus http://prometheus.localhost"
	@echo "    (no authentication)"
	@echo ""
	@echo "  AlertManager http://alertmanager.localhost"
	@echo "    (no authentication)"
	@echo ""
	@echo "  OTel Demo  http://demo.localhost"
	@echo "    (no authentication)"
	@echo "============================================"

open: ## Open all service URLs in browser
	@echo "Opening services in browser..."
	@xdg-open http://grafana.localhost 2>/dev/null || open http://grafana.localhost 2>/dev/null || echo "  Grafana: http://grafana.localhost"
	@xdg-open http://demo.localhost 2>/dev/null || open http://demo.localhost 2>/dev/null || echo "  Demo: http://demo.localhost"

grafana: ## Port-forward Grafana to :3000 (fallback if Ingress unavailable)
	@printf "Grafana: http://localhost:3000 (user: %s / password: %s)\n" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-user}' 2>/dev/null | base64 -d)" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d)"
	@kubectl port-forward -n observability svc/kube-prometheus-stack-grafana 3000:80

prometheus: ## Port-forward Prometheus to :9090 (fallback if Ingress unavailable)
	@echo "Prometheus: http://localhost:9090"
	@kubectl port-forward -n observability svc/kube-prometheus-stack-prometheus 9090:9090

frontend: ## Port-forward OTel Demo frontend to :8080 (fallback if Ingress unavailable)
	@echo "OTel Demo Frontend: http://localhost:8080"
	@kubectl port-forward -n demo svc/frontend-proxy 8080:8080

minio: ## Port-forward MinIO Console to :9001 (fallback if Ingress unavailable)
	@printf "MinIO Console: http://localhost:9001 (user: %s / password: %s)\n" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootUser}' 2>/dev/null | base64 -d)" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootPassword}' 2>/dev/null | base64 -d)"
	@kubectl port-forward -n minio svc/minio-console 9001:9001

ports: ## Open all port-forwards (fallback if Ingress unavailable)
	@echo "============================================"
	@echo "  Starting all port-forwards..."
	@echo "  (Prefer using Ingress: make credentials)"
	@echo "============================================"
	@echo "  Grafana:    http://localhost:3000"
	@printf "              Login: %s / %s\n" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-user}' 2>/dev/null | base64 -d)" "$$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d)"
	@echo "  Prometheus: http://localhost:9090"
	@echo "  Frontend:   http://localhost:8080"
	@echo "  MinIO:      http://localhost:9001"
	@printf "              Login: %s / %s\n" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootUser}' 2>/dev/null | base64 -d)" "$$(kubectl get secret -n minio minio -o jsonpath='{.data.rootPassword}' 2>/dev/null | base64 -d)"
	@echo "============================================"
	@echo ""
	@echo "Press Ctrl+C to stop all."
	@kubectl port-forward -n observability svc/kube-prometheus-stack-grafana 3000:80 &>/dev/null & \
	kubectl port-forward -n observability svc/kube-prometheus-stack-prometheus 9090:9090 &>/dev/null & \
	kubectl port-forward -n demo svc/frontend-proxy 8080:8080 &>/dev/null & \
	kubectl port-forward -n minio svc/minio-console 9001:9001 &>/dev/null & \
	wait

clean: destroy ## Full teardown (alias for destroy)
