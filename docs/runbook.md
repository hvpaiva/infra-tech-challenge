# Operational Runbook

Procedures for diagnosing and resolving common issues in the Observability Lab.

## Prerequisites

```bash
# Ensure kubectl is configured for the correct cluster
kubectl config current-context  # Should be: kind-observability-lab
```

## 1. Pod Not Starting / CrashLoopBackOff

**Symptoms**: Pod stuck in `CrashLoopBackOff`, `Error`, or `OOMKilled`.

**Diagnosis**:

```bash
# Find problematic pods
kubectl get pods -A | grep -Ev 'Running|Completed'

# Check pod events and status
kubectl describe pod -n <namespace> <pod-name>

# Check previous container logs (if restarting)
kubectl logs -n <namespace> <pod-name> --previous

# Check resource usage
kubectl top pods -n <namespace>
```

**Common Causes**:

| Symptom | Cause | Fix |
|---------|-------|-----|
| OOMKilled | Memory limit too low | Increase `limits.memory` in module config |
| CrashLoopBackOff | Config error | Check `kubectl logs` for root cause |
| ImagePullBackOff | Network timeout | Wait 2-3 min (Kind pulls through host Docker) |
| Pending | Insufficient resources | Check `kubectl describe pod` for scheduling events |

## 2. Observability Stack Issues

### Prometheus Not Receiving OTLP Metrics

**Symptoms**: Dashboards show no data for `service_name`, OTLP metrics missing.

```bash
# Verify OTLP receiver is enabled
kubectl get prometheus -n observability -o yaml | grep -A10 otlp

# Check if promoteResourceAttributes is configured (must be camelCase)
kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- \
  wget -qO- 'http://localhost:9090/api/v1/query?query=count%20by%20(service_name)%20(http_server_request_duration_seconds_count)'

# Check Prometheus health
kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- \
  wget -qO- http://localhost:9090/-/healthy
```

**Fix**: Ensure `promoteResourceAttributes` (camelCase, not snake_case) is set in the kube-prometheus-stack Helm values under `prometheusSpec.otlp`.

### Loki Not Receiving Logs

**Symptoms**: No application logs in Grafana/Loki, only `loki-canary` data.

```bash
# Check Loki health
kubectl exec -n observability svc/loki -- wget -qO- http://localhost:3100/ready

# Check Loki labels (should include service_name)
kubectl exec -n observability svc/loki -- wget -qO- http://localhost:3100/loki/api/v1/labels

# Check for storage errors
kubectl logs -n observability -l app.kubernetes.io/name=loki --tail=50 | grep -i "error\|mkdir\|s3"

# Check OTel Collector for Loki export errors
kubectl logs -n demo -l app.kubernetes.io/name=opentelemetry-collector --tail=50 | grep -i "loki\|504"
```

**Fix**: Verify Loki storage config has explicit `storage.type: filesystem` and `storage_config.filesystem.directory`. The Helm chart leaks S3 defaults even with `object_store: filesystem`.

### Tempo Crashing (OOMKilled)

**Symptoms**: Tempo pod restarting frequently, traces lost during restarts.

```bash
# Check restart count
kubectl get pods -n observability -l app.kubernetes.io/name=tempo

# Check for OOMKill
kubectl describe pod -n observability -l app.kubernetes.io/name=tempo | grep -E "OOM|ballast|Restart|Limits"
```

**Fix**: Ensure `memBallastSizeMbs: 0` is set in Tempo Helm values. The default ballast (1024MB) exceeds typical memory limits.

### Grafana Cannot Reach Datasources

```bash
# Check Grafana health
kubectl exec -n observability svc/kube-prometheus-stack-grafana -- \
  wget -qO- http://localhost:3000/api/health

# List configured datasources
kubectl exec -n observability svc/kube-prometheus-stack-grafana -- \
  wget -qO- "http://admin:Obs3rvability!Lab@localhost:3000/api/datasources" 2>/dev/null | python3 -m json.tool
```

### AlertManager Not Showing Alerts

```bash
# Check AlertManager API
kubectl exec -n observability svc/kube-prometheus-stack-alertmanager -- \
  wget -qO- http://localhost:9093/api/v2/alerts

# Check PrometheusRules are loaded
kubectl get prometheusrules -n observability

# Check Prometheus alert evaluation
kubectl exec -n observability svc/kube-prometheus-stack-prometheus -- \
  wget -qO- http://localhost:9090/api/v1/rules | python3 -m json.tool | head -50
```

## 3. Service Mesh Issues

### Linkerd Sidecar Not Injecting

**Symptoms**: Pods show 1/1 instead of 2/2 containers.

```bash
# Check namespace annotation
kubectl get ns demo -o jsonpath='{.metadata.annotations.linkerd\.io/inject}'
# Should output: enabled

# Check proxy injector
kubectl get pods -n linkerd -l linkerd.io/control-plane-component=proxy-injector

# Force re-injection (delete pods to trigger restart)
kubectl rollout restart deployment -n demo <deployment-name>
```

### mTLS Not Working

```bash
# Verify Identity service
kubectl get pods -n linkerd -l linkerd.io/control-plane-component=identity

# Check certificate expiry
kubectl get secret -n linkerd linkerd-identity-issuer -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -dates
```

### ServiceProfiles Not Applied

```bash
# Check if ServiceProfiles exist
kubectl get serviceprofile -n demo

# Re-apply if missing (Terraform may not detect drift)
cd terraform/environments/local/stack
terraform taint 'module.sample_app.null_resource.frontend_service_profile'
terraform apply -target='module.sample_app.null_resource.frontend_service_profile'
```

## 4. Networking Issues

### Ingress Not Routing

```bash
# Check Ingress controller
kubectl get pods -n ingress-nginx

# Check Ingress resources
kubectl get ingress -A

# Test connectivity
curl -s -o /dev/null -w "%{http_code}" http://grafana.localhost/api/health
curl -s -o /dev/null -w "%{http_code}" http://demo.localhost/

# Check Ingress controller logs
kubectl logs -n ingress-nginx -l app.kubernetes.io/component=controller --tail=20
```

### NetworkPolicy Blocking Traffic

```bash
# List all policies
kubectl get networkpolicies -A

# Check Calico is running
kubectl get pods -n kube-system -l k8s-app=calico-node

# Temporarily test without policy (DANGER: only in dev)
# kubectl delete networkpolicy <name> -n <namespace>
```

## 5. Terraform State Issues

### State Lock

```bash
# If Terraform is stuck on a lock
terraform force-unlock <lock-id>
```

### State Drift

```bash
# Detect drift
terraform plan

# If resources were manually deleted
terraform refresh
terraform plan
```

### Recreate a Specific Module

```bash
cd terraform/environments/local/stack

# Taint all resources in a module
terraform taint 'module.observability.helm_release.kube_prometheus_stack'

# Or destroy and recreate just one module
terraform destroy -target='module.observability'
terraform apply -target='module.observability'
```

## 6. Full Recovery

If the cluster is in a bad state and partial fixes aren't working:

```bash
# Option 1: Redeploy stack (keeps cluster)
make destroy-stack   # Requires confirmation
make apply-stack

# Option 2: Full teardown and redeploy
make clean           # Destroys everything (requires confirmation)
make deploy

# Option 3: Nuclear — delete Kind cluster directly
kind delete cluster --name observability-lab
make deploy
```

## 7. Collecting Diagnostics

```bash
# Print full cluster evidence to terminal
make evidence

# Covers: cluster status, validation suite, smoke tests, observability
# stack health, security config, service mesh, resilience, ingress checks.
#
# Pipe to file if needed: make evidence > evidence.txt 2>&1
```

## 8. Key Internal Endpoints

| Service | Internal URL | Health Check |
|---------|-------------|-------------|
| Prometheus | `kube-prometheus-stack-prometheus.observability:9090` | `/-/healthy` |
| Grafana | `kube-prometheus-stack-grafana.observability:80` | `/api/health` |
| Loki | `loki.observability:3100` | `/ready` |
| Loki Gateway | `loki-gateway.observability:80` | `/ready` |
| Tempo | `tempo.observability:3200` | `/ready` |
| AlertManager | `kube-prometheus-stack-alertmanager.observability:9093` | `/api/v2/alerts` |
| Linkerd Identity | `linkerd-identity.linkerd:8080` | Pod status |
| MinIO | `minio.minio:9000` | `/minio/health/live` |
