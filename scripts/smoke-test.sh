#!/usr/bin/env bash
set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
BOLD='\033[1m'
NC='\033[0m'

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); printf "  ${GREEN}[PASS]${NC} %s\n" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf "  ${RED}[FAIL]${NC} %s\n" "$1"; }

section() {
    echo ""
    printf "${BOLD}=== %s ===${NC}\n" "$1"
}

if ! kubectl cluster-info &>/dev/null; then
    printf "${RED}ERROR: Cannot connect to cluster.${NC}\n"
    exit 1
fi

echo "============================================"
echo "  Observability Lab — Smoke Tests"
echo "============================================"
echo "  Date: $(date '+%Y-%m-%d %H:%M:%S')"
echo "============================================"

prom_query() {
    local query="$1"
    local encoded
    encoded=$(python3 -c "import urllib.parse; print(urllib.parse.quote('$query'))")
    kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- \
        wget -qO- "http://localhost:9090/api/v1/query?query=${encoded}" 2>/dev/null || echo ""
}

# -----------------------------------------------
section "1. Frontend"
# -----------------------------------------------

FRONTEND_STATUS=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 --max-time 10 http://demo.localhost/ 2>/dev/null || echo "000")
if [[ "$FRONTEND_STATUS" == "200" ]]; then
    pass "Frontend returns HTTP 200 via Ingress"
else
    fail "Frontend returned HTTP ${FRONTEND_STATUS} (expected 200)"
fi

# -----------------------------------------------
section "2. Prometheus — OTLP Metrics"
# -----------------------------------------------

PROM_RESULT=$(prom_query "count(http_server_request_duration_seconds_count)")
if [[ "$PROM_RESULT" == *'"resultType":"vector"'* ]] && [[ "$PROM_RESULT" != *'"result":[]'* ]]; then
    pass "OTLP metrics present (http_server_request_duration_seconds_count)"
else
    fail "OTLP metrics missing — OTel Collector → Prometheus pipeline broken"
fi

PROM_SVC=$(prom_query 'count by (service_name) (http_server_request_duration_seconds_count{service_name!=""})')
if [[ "$PROM_SVC" == *'"resultType":"vector"'* ]] && [[ "$PROM_SVC" != *'"result":[]'* ]]; then
    pass "service_name label promoted from OTLP resource attributes"
else
    fail "service_name label missing — promoteResourceAttributes misconfigured"
fi

PROM_SLO=$(prom_query "sli:availability:ratio")
if [[ "$PROM_SLO" == *'"resultType":"vector"'* ]] && [[ "$PROM_SLO" != *'"result":[]'* ]]; then
    pass "SLO recording rules active (sli:availability:ratio)"
else
    fail "SLO recording rules not returning data"
fi

# -----------------------------------------------
section "3. Loki — Logs"
# -----------------------------------------------

LOKI_LABELS=$(kubectl exec -n observability deploy/loki-gateway -- wget -qO- "http://loki:3100/loki/api/v1/labels" 2>/dev/null || echo "")
if [[ "$LOKI_LABELS" == *'"status":"success"'* ]]; then
    pass "Loki labels endpoint responding"
else
    fail "Loki labels endpoint not responding — log pipeline broken"
fi

if [[ "$LOKI_LABELS" == *'service_name'* ]]; then
    pass "Loki: service_name label indexed"
else
    fail "Loki: service_name not indexed — OTLP log config broken"
fi

# -----------------------------------------------
section "4. Tempo — Traces"
# -----------------------------------------------

TEMPO_READY=$(kubectl exec -n observability svc/tempo -- wget -qO- "http://localhost:3200/ready" 2>/dev/null || echo "")
if [[ "$TEMPO_READY" == *"ready"* ]]; then
    pass "Tempo ready"
else
    fail "Tempo not ready"
fi

TEMPO_SEARCH=$(kubectl exec -n observability svc/tempo -- wget -qO- "http://localhost:3200/api/search?limit=1" 2>/dev/null || echo "")
if [[ "$TEMPO_SEARCH" == *'"traces"'* ]]; then
    pass "Tempo: traces queryable via search API"
else
    fail "Tempo: no traces found"
fi

TEMPO_STATE=$(kubectl get pods -n observability -l app.kubernetes.io/name=tempo -o jsonpath='{.items[0].status.containerStatuses[0].state}' 2>/dev/null || echo "")
if [[ "$TEMPO_STATE" == *"running"* ]]; then
    pass "Tempo container running (no crash loop)"
else
    fail "Tempo container not in running state — possible OOMKill or crash"
fi

# -----------------------------------------------
section "5. AlertManager — End-to-End"
# -----------------------------------------------

AM_API=$(kubectl exec -n observability svc/kube-prometheus-stack-alertmanager -- wget -qO- "http://localhost:9093/api/v2/alerts" 2>/dev/null || echo "")
if [[ -n "$AM_API" ]]; then
    pass "AlertManager API responding"
else
    fail "AlertManager API not responding"
fi

for PR_NAME in custom-application-alerts slo-recording-rules; do
    if kubectl get prometheusrules -n observability -o name 2>/dev/null | grep -q "$PR_NAME"; then
        pass "PrometheusRule ${PR_NAME} loaded"
    else
        fail "PrometheusRule ${PR_NAME} not found"
    fi
done

WATCHDOG=$(prom_query 'ALERTS{alertname="Watchdog",alertstate="firing"}')
if [[ "$WATCHDOG" == *'"resultType":"vector"'* ]] && [[ "$WATCHDOG" != *'"result":[]'* ]]; then
    pass "Watchdog alert firing (Prometheus → AlertManager pipeline OK)"
else
    fail "Watchdog alert not firing — alert pipeline broken"
fi

PROM_RULES=$(kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- \
    wget -qO- "http://localhost:9090/api/v1/rules?type=alert" 2>/dev/null || echo "")
CUSTOM_RULES_LOADED=0
for RULE_NAME in HighErrorRate HighLatency PodCrashLooping PersistentVolumeAlmostFull; do
    if [[ "$PROM_RULES" == *"$RULE_NAME"* ]]; then
        CUSTOM_RULES_LOADED=$((CUSTOM_RULES_LOADED + 1))
    fi
done
if [[ "$CUSTOM_RULES_LOADED" -eq 4 ]]; then
    pass "All 4 custom alert rules loaded in Prometheus"
else
    fail "Only ${CUSTOM_RULES_LOADED}/4 custom alert rules loaded in Prometheus"
fi

ACTIVE_ALERTS=$(prom_query 'count(ALERTS{alertstate="firing"})')
ALERT_COUNT=$(echo "$ACTIVE_ALERTS" | python3 -c "import sys,json; r=json.load(sys.stdin); print(r['data']['result'][0]['value'][1] if r['data']['result'] else '0')" 2>/dev/null || echo "0")
pass "${ALERT_COUNT} active alert(s) firing"

# -----------------------------------------------
section "6. Grafana — Datasources & Dashboards"
# -----------------------------------------------

GRAFANA_HEALTH=$(kubectl exec -n observability svc/kube-prometheus-stack-grafana -- wget -qO- "http://localhost:3000/api/health" 2>/dev/null || echo "")
if [[ "$GRAFANA_HEALTH" == *"ok"* ]]; then
    pass "Grafana health OK"
else
    fail "Grafana health check failed"
fi

GRAFANA_PASS=$(kubectl get secret -n observability kube-prometheus-stack-grafana -o jsonpath='{.data.admin-password}' 2>/dev/null | base64 -d)
GRAFANA_DS=$(curl -s --connect-timeout 5 --max-time 10 -u "admin:${GRAFANA_PASS}" http://grafana.localhost/api/datasources 2>/dev/null || echo "")
if [[ "$GRAFANA_DS" == *"Loki"* ]] && [[ "$GRAFANA_DS" == *"Tempo"* ]]; then
    pass "Loki and Tempo datasources configured"
else
    fail "Datasources incomplete — Loki and/or Tempo missing"
fi

DASHBOARD_COUNT=$(kubectl get configmaps -A -l grafana_dashboard=1 --no-headers 2>/dev/null | wc -l)
if [[ "$DASHBOARD_COUNT" -ge 6 ]]; then
    pass "${DASHBOARD_COUNT} dashboard ConfigMaps provisioned"
else
    fail "Only ${DASHBOARD_COUNT} dashboards (expected >= 6)"
fi

# -----------------------------------------------
section "7. Linkerd — mTLS & Service Mesh"
# -----------------------------------------------

if kubectl get pods -n linkerd -l linkerd.io/control-plane-component=identity --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "Identity service running (mTLS active)"
else
    fail "Identity service not running — mTLS is broken"
fi

MESHED=$(kubectl get pods -n demo --no-headers 2>/dev/null | grep -c '2/2' || echo 0)
if [[ "$MESHED" -ge 5 ]]; then
    pass "${MESHED} meshed pods in demo (2/2 containers)"
else
    fail "Only ${MESHED} meshed pods (expected >= 5) — sidecar injection broken"
fi

SP_COUNT=$(kubectl get serviceprofile -n demo --no-headers 2>/dev/null | wc -l)
if [[ "$SP_COUNT" -ge 3 ]]; then
    pass "${SP_COUNT} ServiceProfiles configured"
else
    fail "Only ${SP_COUNT} ServiceProfiles (expected 3)"
fi

HB_ERRORS=$(kubectl get pods -n linkerd --no-headers 2>/dev/null | { grep 'heartbeat.*Error' || true; } | wc -l)
if [[ "$HB_ERRORS" -eq 0 ]]; then
    pass "No heartbeat errors"
else
    fail "${HB_ERRORS} heartbeat pods in Error state"
fi

# -----------------------------------------------
section "8. PVCs — Persistence"
# -----------------------------------------------

for NS in observability minio; do
    PVC_BOUND=$(kubectl get pvc -n "$NS" --no-headers 2>/dev/null | grep -c 'Bound' || echo 0)
    if [[ "$PVC_BOUND" -ge 1 ]]; then
        pass "${PVC_BOUND} Bound PVC(s) in ${NS}"
    else
        fail "No Bound PVCs in ${NS}"
    fi
done

# -----------------------------------------------
section "9. Ingress — Connectivity"
# -----------------------------------------------

if kubectl get pods -n ingress-nginx --no-headers 2>/dev/null | grep -q 'Running'; then
    pass "NGINX Ingress Controller running"
else
    fail "NGINX Ingress Controller not running"
fi

for URL_CHECK in "grafana.localhost/api/health:Grafana" "demo.localhost/:Demo" "prometheus.localhost/-/healthy:Prometheus" "minio.localhost/:MinIO Console"; do
    URL="http://$(echo "$URL_CHECK" | cut -d: -f1)"
    LABEL=$(echo "$URL_CHECK" | cut -d: -f2)
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 5 --max-time 10 "$URL" 2>/dev/null || echo "000")
    if [[ "$STATUS" == "200" ]]; then
        pass "${LABEL} accessible via Ingress"
    else
        fail "${LABEL} returned HTTP ${STATUS} via Ingress"
    fi
done

# -----------------------------------------------
section "10. MinIO — Remote State Backend"
# -----------------------------------------------

if kubectl exec -n minio svc/minio -- curl -sf --max-time 5 "http://localhost:9000/minio/health/live" &>/dev/null; then
    pass "MinIO health endpoint OK"
else
    fail "MinIO health endpoint not responding"
fi

MINIO_BUCKET=$(kubectl exec -n minio svc/minio -- curl -sf --max-time 5 "http://localhost:9000/minio/health/cluster" &>/dev/null; echo $?)
if [[ "$MINIO_BUCKET" == "0" ]]; then
    pass "MinIO cluster health OK"
else
    fail "MinIO cluster health check failed"
fi

# -----------------------------------------------
section "11. HPA — Scaling Readiness"
# -----------------------------------------------

HPA_LINES=$(kubectl get hpa -n demo --no-headers 2>/dev/null || echo "")
if [[ -z "$HPA_LINES" ]]; then
    fail "No HPAs found in demo namespace"
else
    HPA_UNKNOWN=0
    HPA_TOTAL=0
    while IFS= read -r line; do
        HPA_NAME=$(echo "$line" | awk '{print $1}')
        HPA_TARGETS=$(echo "$line" | awk '{print $2}')
        HPA_MINPODS=$(echo "$line" | awk '{print $3}')
        HPA_MAXPODS=$(echo "$line" | awk '{print $4}')
        HPA_REPLICAS=$(echo "$line" | awk '{print $5}')
        HPA_TOTAL=$((HPA_TOTAL + 1))

        if [[ "$HPA_TARGETS" == *"<unknown>"* ]]; then
            fail "HPA ${HPA_NAME}: targets show <unknown>"
            HPA_UNKNOWN=$((HPA_UNKNOWN + 1))
        fi

        if [[ "$HPA_REPLICAS" =~ ^[0-9]+$ ]] && [[ "$HPA_MINPODS" =~ ^[0-9]+$ ]] && [[ "$HPA_MAXPODS" =~ ^[0-9]+$ ]]; then
            if [[ "$HPA_REPLICAS" -lt "$HPA_MINPODS" ]] || [[ "$HPA_REPLICAS" -gt "$HPA_MAXPODS" ]]; then
                fail "HPA ${HPA_NAME}: ${HPA_REPLICAS} replicas out of bounds [${HPA_MINPODS}-${HPA_MAXPODS}]"
            fi
        fi
    done <<< "$HPA_LINES"

    if [[ "$HPA_UNKNOWN" -eq 0 ]]; then
        pass "All ${HPA_TOTAL} HPA(s) receiving metrics"
    fi
fi

# -----------------------------------------------
section "12. RBAC — Enforcement"
# -----------------------------------------------

if kubectl auth can-i delete pods -n observability --as=system:serviceaccount:observability:observability-viewer &>/dev/null; then
    fail "observability-viewer CAN delete pods — too permissive"
else
    pass "observability-viewer cannot delete pods"
fi

if kubectl auth can-i get secrets -n observability --as=system:serviceaccount:observability:observability-viewer &>/dev/null; then
    fail "observability-viewer CAN read secrets — too permissive"
else
    pass "observability-viewer cannot read secrets"
fi

if kubectl auth can-i delete deployments -n demo --as=system:serviceaccount:demo:demo-viewer &>/dev/null; then
    fail "demo-viewer CAN delete deployments — too permissive"
else
    pass "demo-viewer cannot delete deployments"
fi

# -----------------------------------------------
section "13. NetworkPolicy — Enforcement"
# -----------------------------------------------

NP_RESULT=$(kubectl run netpol-test --rm -i --restart=Never --timeout=20s \
    --image=busybox:1.36 -n default -- \
    wget -qO- --timeout=5 "http://kube-prometheus-stack-grafana.observability.svc.cluster.local:80/api/health" 2>&1 || echo "BLOCKED")
kubectl delete pod netpol-test -n default --ignore-not-found=true &>/dev/null || true

if [[ "$NP_RESULT" == *"ok"* ]] || [[ "$NP_RESULT" == *"database"* ]]; then
    fail "default namespace CAN reach Grafana — NetworkPolicies not enforcing"
else
    pass "default namespace BLOCKED from reaching Grafana"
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
    exit 1
fi

echo ""
printf "  ${GREEN}All smoke tests passed.${NC}\n"
exit 0
