#!/usr/bin/env bash
set -euo pipefail

# Observability Lab — Evidence Capture
#
# Prints full cluster evidence to stdout for review.

BOLD='\033[1m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m'

divider() { printf "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}\n"; }
section() { echo ""; divider; printf "${BOLD}  %s${NC}\n" "$1"; divider; echo ""; }

# Helper: format JSON for readability (falls back to raw if python3 unavailable)
fmt_json() { python3 -m json.tool 2>/dev/null || cat; }

if ! kubectl cluster-info &>/dev/null; then
    printf "\033[0;31mERROR: Cannot connect to cluster.\033[0m\n"
    exit 1
fi

echo ""
printf "${BOLD}============================================${NC}\n"
printf "${BOLD}  Observability Lab — Evidence${NC}\n"
printf "${BOLD}============================================${NC}\n"
echo "  Date: $(date '+%Y-%m-%d %H:%M:%S')"
printf "${BOLD}============================================${NC}\n"

# --- 1. Cluster ---
section "1. Cluster Status"

printf "${GREEN}Nodes:${NC}\n"
kubectl get nodes -o wide 2>/dev/null || echo "No nodes"
echo ""

printf "${GREEN}All Pods:${NC}\n"
kubectl get pods -A --sort-by=.metadata.namespace 2>/dev/null || echo "No pods"

# --- 2. Validation ---
section "2. Infrastructure Validation"
./scripts/validate.sh 2>&1 || true

section "3. Smoke Tests"
./scripts/smoke-test.sh 2>&1 || true

# --- 4. Observability ---
section "4. Observability Stack"

printf "${GREEN}Prometheus Health:${NC} "
kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- wget -qO- http://localhost:9090/-/healthy 2>/dev/null || echo "Could not reach"
echo ""

printf "${GREEN}OTLP Metrics (service_name):${NC}\n"
kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- wget -qO- 'http://localhost:9090/api/v1/query?query=count%20by%20(service_name)%20(http_server_request_duration_seconds_count%7Bservice_name!%3D%22%22%7D)' 2>/dev/null | fmt_json || echo "Could not query"
echo ""

printf "${GREEN}Loki Labels:${NC}\n"
kubectl exec -n observability deploy/loki-gateway -- wget -qO- "http://loki:3100/loki/api/v1/labels" 2>/dev/null | fmt_json || echo "Could not reach"
echo ""

printf "${GREEN}Loki service_name Values:${NC}\n"
kubectl exec -n observability deploy/loki-gateway -- wget -qO- "http://loki:3100/loki/api/v1/label/service_name/values" 2>/dev/null | fmt_json || echo "Could not reach"
echo ""

printf "${GREEN}Tempo:${NC} "
kubectl exec -n observability svc/tempo -- wget -qO- "http://localhost:3200/ready" 2>/dev/null || echo "Could not reach"
echo ""

printf "${GREEN}Grafana:${NC} "
kubectl exec -n observability svc/kube-prometheus-stack-grafana -- wget -qO- http://localhost:3000/api/health 2>/dev/null | fmt_json || echo "Could not reach"
echo ""

printf "${GREEN}AlertManager Alerts:${NC}\n"
kubectl exec -n observability svc/kube-prometheus-stack-alertmanager -- wget -qO- "http://localhost:9093/api/v2/alerts" 2>/dev/null | fmt_json || echo "Could not reach"

# --- 5. Security ---
section "5. Security"

printf "${GREEN}NetworkPolicies:${NC}\n"
kubectl get networkpolicies -A 2>/dev/null || echo "None"
echo ""

printf "${GREEN}ClusterRoles (custom):${NC}\n"
kubectl get clusterroles | grep -E 'observability|demo' 2>/dev/null || echo "None"
echo ""

printf "${GREEN}Roles (demo):${NC}\n"
kubectl get roles -n demo 2>/dev/null || echo "None"
echo ""

printf "${GREEN}Sealed Secrets:${NC}\n"
kubectl get pods -n kube-system -l app.kubernetes.io/name=sealed-secrets 2>/dev/null || echo "Not found"

# --- 6. Service Mesh ---
section "6. Service Mesh"

printf "${GREEN}Linkerd Control Plane:${NC}\n"
kubectl get pods -n linkerd 2>/dev/null || echo "Not found"
echo ""

printf "${GREEN}Meshed Pods (2/2 = app + linkerd-proxy):${NC}\n"
kubectl get pods -n demo 2>/dev/null || echo "Not found"
echo ""

printf "${GREEN}ServiceProfiles:${NC}\n"
kubectl get serviceprofile -n demo 2>/dev/null || echo "None"

# --- 7. Resilience ---
section "7. Resilience"

printf "${GREEN}PodDisruptionBudgets:${NC}\n"
kubectl get pdb -A 2>/dev/null || echo "None"
echo ""

printf "${GREEN}HorizontalPodAutoscalers:${NC}\n"
kubectl get hpa -n demo 2>/dev/null || echo "None"
echo ""

printf "${GREEN}PVCs:${NC}\n"
kubectl get pvc -A 2>/dev/null || echo "None"

# --- 8. Ingress ---
section "8. Ingress"

printf "${GREEN}Ingress Resources:${NC}\n"
kubectl get ingress -A 2>/dev/null || echo "None"
echo ""

printf "${GREEN}HTTP Checks:${NC}\n"
for url in "http://grafana.localhost/api/health" "http://demo.localhost/" "http://prometheus.localhost/-/healthy" "http://minio.localhost/"; do
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 --max-time 10 "$url" 2>/dev/null || echo "000")
    printf "  %-45s → HTTP %s\n" "$url" "$STATUS"
done

# --- Done ---
echo ""
divider
printf "${BOLD}  Evidence capture complete.${NC}\n"
divider
echo ""
