# Quick Start Guide

Step-by-step guide to deploy the Observability Lab on a clean machine.

## Requirements

| Tool | Minimum Version | Purpose |
|------|----------------|---------|
| Docker | 20.x+ | Container runtime for Kind nodes |
| Terraform | 1.5+ | Infrastructure as Code |
| Kind | 0.20+ | Local Kubernetes cluster |
| kubectl | 1.27+ | Kubernetes CLI |

### Automated Setup

Run the setup script to install all prerequisites:

```bash
./scripts/setup.sh
```

This detects your OS (Linux/macOS) and installs missing tools.

### Manual Verification

```bash
make preflight
```

## Deploy

### Single Command

```bash
make deploy
```

This runs: **preflight** → **init** → **apply**. After deploy completes, wait 2-3 minutes for the load generator to produce data, then run `make verify` to validate.

### Expected Timing

| Phase | Duration |
|-------|----------|
| `make apply-cluster` (Kind + Calico + Ingress) | ~2-3 min |
| `make apply-stack` (all workloads) | ~5-8 min |
| Pod stabilization (all Running) | ~3-5 min |
| Load generator producing data | ~2-3 min after pods Running |
| **Total (first deploy)** | **~12-19 min** |

Subsequent deploys are faster since Docker images are cached locally.

### Step-by-Step

```bash
# 1. Initialize Terraform providers (both stages)
make init

# 2. Create the Kind cluster (Stage 1)
make apply-cluster

# 3. Deploy all workloads (Stage 2)
make apply-stack

# 4. Validate everything is running
make test
```

### What Gets Deployed

1. **Kind cluster** — 3 nodes (1 control-plane + 2 workers) with Calico CNI
2. **NGINX Ingress Controller** — routes *.localhost to services
3. **Linkerd** — service mesh with automatic mTLS
4. **MinIO** — S3-compatible storage for remote state
5. **Prometheus + Grafana + AlertManager** — metrics and alerting
6. **Loki** — log aggregation
7. **Tempo** — distributed tracing
8. **OTel Demo** — 12+ microservices generating real telemetry
9. **RBAC + NetworkPolicies + Sealed Secrets** — security layer

## Access Services

After deploy, services are available via Ingress (no port-forward needed):

| Service | URL | Credentials |
|---------|-----|-------------|
| Grafana | http://grafana.localhost | admin / Obs3rvability!Lab |
| Prometheus | http://prometheus.localhost | (none) |
| AlertManager | http://alertmanager.localhost | (none) |
| OTel Demo | http://demo.localhost | (none) |
| MinIO Console | http://minio.localhost | minioadmin / Min10!Obs3rvLab |

```bash
# Show all credentials (reads from cluster secrets)
make credentials

# Open Grafana and Demo in browser
make open
```

### Port-Forward Fallback

If Ingress is not available, use port-forward:

```bash
make ports    # All services at once
make grafana  # Grafana at http://localhost:3000
```

## Validate

### Infrastructure Checks (40+ items)

```bash
make test
```

Validates: cluster, namespaces, CNI, service mesh, observability stack, demo app, security, resilience, telemetry pipelines, functional health, persistence, and ingress.

### Functional Smoke Tests

```bash
make smoke-test
```

Tests real data flow: Prometheus OTLP metrics, Loki log labels, Tempo readiness, Grafana health, and Ingress connectivity.

![make test output](screenshots/make_test_part_1.png)

![make test output (continued)](screenshots/make_test_part_2.png)

![make smoke-test output](screenshots/make_smoke-test_part_1.png)

![make smoke-test output (continued)](screenshots/make_smoke-test_part_2.png)

## Explore Grafana

After deploy, open http://grafana.localhost and explore:

1. **Cluster Health** — node CPU/memory, pod counts
2. **Application Metrics (RED)** — rate, errors, duration per service
3. **SLO Tracking** — availability SLI, error budget, latency P99
4. **Cost Overview** — resource requests vs actual usage
5. **Linkerd Overview** — mesh-wide success rate
6. **Linkerd Per-Service** — per-service mTLS and latency

![Cluster Health Dashboard](screenshots/ClusterHealthDash.png)

![Application Metrics (RED Method)](screenshots/ApplicationMetricDash.png)

### View Logs

Go to **Explore** → select **Loki** datasource → query:

```logql
{service_name!=""}
```

> **Note**: Not all OTel demo services emit OTLP logs with `service_name`. This varies by language SDK maturity. Metrics and traces have correct service names. See [concepts.md](concepts.md) for details.

![Loki Explorer — application logs](screenshots/LokiExplorer.png)

### View Traces

Go to **Explore** → select **Tempo** datasource → search by service name.

![Tempo Explorer — distributed traces](screenshots/TraceExplorer.png)

## Tear Down

```bash
make clean
# or: make destroy
```

This destroys all Kubernetes resources and deletes the Kind cluster.

## Troubleshooting

If smoke tests fail right after deploy, wait 2-3 minutes for the load generator to produce data, then re-run `make smoke-test`.

If `*.localhost` URLs don't resolve, add entries to `/etc/hosts`:

```
127.0.0.1 grafana.localhost prometheus.localhost alertmanager.localhost demo.localhost minio.localhost
```

For all other issues, see the [Operational Runbook](runbook.md).
