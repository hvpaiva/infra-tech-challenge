#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
BOLD='\033[1m'
NC='\033[0m'

PASS=0
FAIL=0

CLUSTER_NAME="${CLUSTER_NAME:-observability-lab}"

pass() { PASS=$((PASS + 1)); printf "  ${GREEN}[PASS]${NC} %s\n" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf "  ${RED}[FAIL]${NC} %s\n" "$1"; }

section() {
    echo ""
    printf "${BOLD}=== %s ===${NC}\n" "$1"
}

if ! kubectl cluster-info &>/dev/null; then
    printf "${RED}ERROR: Cannot connect to Kubernetes cluster.${NC}\n"
    exit 1
fi

echo "============================================"
echo "  Observability Lab — Validation Suite"
echo "============================================"
echo "  Cluster: ${CLUSTER_NAME}"
echo "  Context: $(kubectl config current-context 2>/dev/null || echo 'unknown')"
echo "  Date:    $(date '+%Y-%m-%d %H:%M:%S')"
echo "============================================"

# -----------------------------------------------
section "1. Cluster"
# -----------------------------------------------

if kind get clusters 2>/dev/null | grep -q "^${CLUSTER_NAME}$"; then
    pass "Kind cluster '${CLUSTER_NAME}' exists"
else
    fail "Kind cluster '${CLUSTER_NAME}' not found"
fi

READY_NODES=$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready' || echo 0)
if [[ "$READY_NODES" -ge 3 ]]; then
    pass "Cluster has ${READY_NODES} Ready nodes (expected >= 3)"
else
    fail "Cluster has ${READY_NODES} Ready nodes (expected >= 3)"
fi

# -----------------------------------------------
section "2. Namespaces"
# -----------------------------------------------

for NS in linkerd minio observability demo; do
    if kubectl get namespace "$NS" &>/dev/null; then
        pass "Namespace '${NS}' exists"
    else
        fail "Namespace '${NS}' not found"
    fi
done

# -----------------------------------------------
section "3. CNI — Calico"
# -----------------------------------------------

CALICO_PODS=$(kubectl get pods -n kube-system -l k8s-app=calico-node --no-headers 2>/dev/null | grep -c 'Running' || echo 0)
if [[ "$CALICO_PODS" -ge 3 ]]; then
    pass "Calico CNI: ${CALICO_PODS} calico-node pods Running"
else
    fail "Calico CNI: only ${CALICO_PODS} calico-node pods Running (expected >= 3)"
fi

# -----------------------------------------------
section "4. Service Mesh — Linkerd"
# -----------------------------------------------

LINKERD_RUNNING=$(kubectl get pods -n linkerd --no-headers 2>/dev/null | grep -c 'Running' || echo 0)
if [[ "$LINKERD_RUNNING" -ge 1 ]]; then
    pass "Linkerd control plane: ${LINKERD_RUNNING} pods Running"
else
    fail "Linkerd control plane: no pods running"
fi

if kubectl get pods -n linkerd -l linkerd.io/control-plane-component=identity --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Linkerd Identity service running (mTLS)"
else
    fail "Linkerd Identity service not running"
fi

# -----------------------------------------------
section "5. Observability Stack"
# -----------------------------------------------

if kubectl get pods -n observability -l app.kubernetes.io/name=prometheus --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Prometheus is running"
else
    fail "Prometheus is not running"
fi

if kubectl get pods -n observability -l app.kubernetes.io/name=grafana --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Grafana is running"
else
    fail "Grafana is not running"
fi

if kubectl get pods -n observability --no-headers 2>/dev/null | grep -q 'alertmanager.*Running'; then
    pass "AlertManager is running"
else
    fail "AlertManager is not running"
fi

LOKI_STATUS=$(kubectl get pods -n observability -l app.kubernetes.io/name=loki --no-headers 2>/dev/null || echo "")
if echo "$LOKI_STATUS" | grep -q 'Running'; then
    pass "Loki is running"
else
    fail "Loki is not running"
fi

TEMPO_STATUS=$(kubectl get pods -n observability -l app.kubernetes.io/name=tempo --no-headers 2>/dev/null || echo "")
if echo "$TEMPO_STATUS" | grep -q 'Running'; then
    pass "Tempo is running"
else
    fail "Tempo is not running"
fi

if kubectl get pods -n kube-system -l app.kubernetes.io/name=metrics-server --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Metrics Server is running (kube-system)"
else
    fail "Metrics Server is not running"
fi

# -----------------------------------------------
section "5b. Pod Health"
# -----------------------------------------------

for NS in observability demo; do
    CRASH_PODS=$(kubectl get pods -n "$NS" --no-headers 2>/dev/null | grep -E 'CrashLoopBackOff|OOMKilled|Error' || true)
    if [[ -n "$CRASH_PODS" ]]; then
        while IFS= read -r line; do
            POD_NAME=$(echo "$line" | awk '{print $1}')
            POD_STATUS=$(echo "$line" | awk '{print $3}')
            fail "Pod ${NS}/${POD_NAME} is in ${POD_STATUS}"
        done <<< "$CRASH_PODS"
    else
        pass "No CrashLoopBackOff/OOMKilled pods in ${NS}"
    fi
done

# -----------------------------------------------
section "6. Sample Application — OTel Demo"
# -----------------------------------------------

DEMO_RUNNING=$(kubectl get pods -n demo --no-headers 2>/dev/null | grep -c 'Running' || echo 0)
if [[ "$DEMO_RUNNING" -ge 5 ]]; then
    pass "OTel Demo: ${DEMO_RUNNING} pods Running"
else
    fail "OTel Demo: only ${DEMO_RUNNING} pods Running (expected >= 5)"
fi

MESHED_PODS=$(kubectl get pods -n demo --no-headers 2>/dev/null | grep -c '2/2' || echo 0)
if [[ "$MESHED_PODS" -ge 3 ]]; then
    pass "Linkerd sidecar injected: ${MESHED_PODS} pods with 2/2 containers"
else
    fail "Linkerd sidecar: only ${MESHED_PODS} pods with 2/2 containers"
fi

if kubectl get pods -n demo -l app.kubernetes.io/name=opentelemetry-collector --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "OTel Collector is running"
else
    fail "OTel Collector is not running"
fi

# -----------------------------------------------
section "7. Security"
# -----------------------------------------------

NP_OBS=$(kubectl get networkpolicies -n observability --no-headers 2>/dev/null | wc -l)
NP_DEMO=$(kubectl get networkpolicies -n demo --no-headers 2>/dev/null | wc -l)
NP_TOTAL=$((NP_OBS + NP_DEMO))
if [[ "$NP_TOTAL" -ge 10 ]]; then
    pass "NetworkPolicies: ${NP_TOTAL} policies (${NP_OBS} in observability, ${NP_DEMO} in demo)"
else
    fail "NetworkPolicies: only ${NP_TOTAL} found (expected >= 10)"
fi

for ROLE in observability-admin observability-viewer; do
    if kubectl get clusterrole "$ROLE" &>/dev/null; then
        pass "ClusterRole '${ROLE}' exists"
    else
        fail "ClusterRole '${ROLE}' not found"
    fi
done

for ROLE in demo-admin demo-viewer; do
    if kubectl get role "$ROLE" -n demo &>/dev/null; then
        pass "Role '${ROLE}' exists in demo namespace"
    else
        fail "Role '${ROLE}' not found in demo namespace"
    fi
done

if kubectl get pods -n kube-system -l app.kubernetes.io/name=sealed-secrets --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Sealed Secrets controller is running"
else
    fail "Sealed Secrets controller is not running"
fi

if kubectl get secret example-sealed-secret -n observability &>/dev/null; then
    pass "Sealed Secrets example secret exists"
else
    fail "Sealed Secrets example secret not found"
fi

# -----------------------------------------------
section "8. HA & Resilience"
# -----------------------------------------------

PDB_OBS=$(kubectl get pdb -n observability --no-headers 2>/dev/null | wc -l)
PDB_DEMO=$(kubectl get pdb -n demo --no-headers 2>/dev/null | wc -l)
PDB_TOTAL=$((PDB_OBS + PDB_DEMO))
if [[ "$PDB_TOTAL" -ge 6 ]]; then
    pass "PodDisruptionBudgets: ${PDB_TOTAL} total (${PDB_OBS} in observability, ${PDB_DEMO} in demo)"
else
    fail "PodDisruptionBudgets: only ${PDB_TOTAL} found (expected >= 6)"
fi

HPA_COUNT=$(kubectl get hpa -n demo --no-headers 2>/dev/null | wc -l)
if [[ "$HPA_COUNT" -ge 2 ]]; then
    pass "HorizontalPodAutoscalers: ${HPA_COUNT} HPAs in demo namespace"
else
    fail "HorizontalPodAutoscalers: only ${HPA_COUNT} found (expected >= 2)"
fi

# -----------------------------------------------
section "9. Advanced Features"
# -----------------------------------------------

SP_COUNT=$(kubectl get serviceprofile -n demo --no-headers 2>/dev/null | wc -l)
if [[ "$SP_COUNT" -ge 3 ]]; then
    pass "ServiceProfiles: ${SP_COUNT} profiles in demo namespace"
else
    fail "ServiceProfiles: only ${SP_COUNT} found (expected >= 3)"
fi

DASHBOARD_CMS=$(kubectl get configmaps -A -l grafana_dashboard=1 --no-headers 2>/dev/null | wc -l)
if [[ "$DASHBOARD_CMS" -ge 4 ]]; then
    pass "Grafana dashboards: ${DASHBOARD_CMS} dashboard ConfigMaps"
else
    fail "Grafana dashboards: only ${DASHBOARD_CMS} found (expected >= 4)"
fi

PR_COUNT=$(kubectl get prometheusrules -n observability --no-headers 2>/dev/null | wc -l)
if [[ "$PR_COUNT" -ge 1 ]]; then
    pass "PrometheusRules: ${PR_COUNT} rules in observability namespace"
else
    fail "PrometheusRules: none found"
fi

if kubectl get pods -n minio --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "MinIO is running"
else
    fail "MinIO is not running"
fi

# -----------------------------------------------
section "10. Telemetry Pipelines"
# -----------------------------------------------

OTELCOL_CM=$(kubectl get configmaps -n demo --no-headers 2>/dev/null | grep -c 'otel' || echo 0)
if [[ "$OTELCOL_CM" -ge 1 ]]; then
    pass "OTel Collector configuration present"
else
    fail "OTel Collector ConfigMap not found"
fi

for SVC_CHECK in "tempo:observability:Tempo" "loki-gateway:observability:Loki Gateway"; do
    SVC_NAME=$(echo "$SVC_CHECK" | cut -d: -f1)
    SVC_NS=$(echo "$SVC_CHECK" | cut -d: -f2)
    SVC_LABEL=$(echo "$SVC_CHECK" | cut -d: -f3)
    if kubectl get svc "$SVC_NAME" -n "$SVC_NS" &>/dev/null; then
        pass "Service '${SVC_LABEL}' endpoint available (${SVC_NAME}.${SVC_NS})"
    else
        fail "Service '${SVC_LABEL}' not found in ${SVC_NS}"
    fi
done

# -----------------------------------------------
section "11. Functional Validation"
# -----------------------------------------------

PROM_HEALTH=$(kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- wget -qO- http://localhost:9090/-/healthy 2>/dev/null || echo "")
if [[ -n "$PROM_HEALTH" ]]; then
    pass "Prometheus health check OK"
else
    fail "Prometheus health check failed"
fi

GRAFANA_HEALTH=$(kubectl exec -n observability svc/kube-prometheus-stack-grafana -- wget -qO- http://localhost:3000/api/health 2>/dev/null || echo "")
if [[ "$GRAFANA_HEALTH" == *"ok"* ]]; then
    pass "Grafana health check OK"
else
    fail "Grafana health check failed"
fi

TEMPO_READY=$(kubectl exec -n observability svc/tempo -- wget -qO- http://localhost:3200/ready 2>/dev/null || echo "")
if [[ "$TEMPO_READY" == *"ready"* ]]; then
    pass "Tempo readiness check OK"
else
    fail "Tempo readiness check failed"
fi

LOKI_READY=$(kubectl exec -n observability deploy/loki-gateway -- wget -qO- http://loki:3100/ready 2>/dev/null || echo "")
if [[ "$LOKI_READY" == *"ready"* ]]; then
    pass "Loki readiness check OK"
else
    fail "Loki readiness check failed"
fi

# -----------------------------------------------
section "12. Persistence"
# -----------------------------------------------

LOKI_PVC=$(kubectl get pvc -n observability --no-headers 2>/dev/null | grep -c 'Bound' || echo 0)
if [[ "$LOKI_PVC" -ge 1 ]]; then
    pass "Loki PVC: ${LOKI_PVC} PVC(s) Bound in observability namespace"
else
    fail "Loki PVC: no Bound PVCs in observability"
fi

MINIO_PVC=$(kubectl get pvc -n minio --no-headers 2>/dev/null | grep -c 'Bound' || echo 0)
if [[ "$MINIO_PVC" -ge 1 ]]; then
    pass "MinIO PVC: ${MINIO_PVC} PVC(s) Bound in minio namespace"
else
    fail "MinIO PVC: no Bound PVCs in minio"
fi

# -----------------------------------------------
section "13. Ingress"
# -----------------------------------------------

if kubectl get pods -n ingress-nginx --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "NGINX Ingress Controller is running"
else
    fail "NGINX Ingress Controller not found"
fi

INGRESS_OBS=$(kubectl get ingress -n observability --no-headers 2>/dev/null | wc -l)
INGRESS_DEMO=$(kubectl get ingress -n demo --no-headers 2>/dev/null | wc -l)
INGRESS_MINIO=$(kubectl get ingress -n minio --no-headers 2>/dev/null | wc -l)
INGRESS_TOTAL=$((INGRESS_OBS + INGRESS_DEMO + INGRESS_MINIO))
if [[ "$INGRESS_TOTAL" -ge 4 ]]; then
    pass "Ingress resources: ${INGRESS_TOTAL} total"
else
    fail "Ingress resources: only ${INGRESS_TOTAL} found (expected >= 4)"
fi

# -----------------------------------------------
# Summary
# -----------------------------------------------

echo ""
echo "============================================"
TOTAL=$((PASS + FAIL))
printf "  ${BOLD}Results:${NC} ${GREEN}%d passed${NC}, ${RED}%d failed${NC}  (total: %d)\n" "$PASS" "$FAIL" "$TOTAL"
echo "============================================"

if [[ "$FAIL" -gt 0 ]]; then
    echo ""
    printf "  ${RED}%d check(s) failed.${NC}\n" "$FAIL"
    echo ""
    exit 1
fi

echo ""
printf "  ${GREEN}All checks passed. Infrastructure is healthy.${NC}\n"
echo ""
exit 0
