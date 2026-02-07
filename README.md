# Observability Lab

Local Kubernetes observability platform managed entirely with Terraform. A single `make deploy` provisions a Kind cluster with full-stack observability (Prometheus, Grafana, Loki, Tempo), a Linkerd service mesh, an OpenTelemetry demo application, and a production-grade security layer.

## What This Project Demonstrates

- **Unified telemetry pipeline** — traces, metrics, and logs all flow through OTLP, collected by a single OTel Collector and routed to dedicated backends
- **Infrastructure as Code** — 6 Terraform modules across 2 stages, with explicit dependency chains and no manual steps
- **Service mesh with mTLS** — Linkerd auto-injects sidecars, encrypts all pod-to-pod traffic, and provides per-route retries/timeouts
- **Security in depth** — Calico NetworkPolicies (default deny + explicit allow), RBAC roles, Sealed Secrets
- **SLO-driven monitoring** — recording rules for availability SLI, latency P99, and error budget, visualized in Grafana
- **Automated validation** — 40+ infrastructure checks and functional smoke tests that verify real data flow, alert pipelines, RBAC enforcement, and NetworkPolicy enforcement

## Architecture

```mermaid
flowchart TD
    subgraph kind["Kind Cluster (observability-lab)"]
        direction TB

        subgraph cp["Control Plane"]
            API[API Server]
            INGRESS[NGINX Ingress]
        end

        subgraph calico["CNI: Calico"]
            NP[NetworkPolicies]
        end

        subgraph linkerd-ns["namespace: linkerd"]
            LC[Linkerd Control Plane]
            LI[Identity Service]
        end

        subgraph minio-ns["namespace: minio"]
            MINIO[MinIO S3]
        end

        subgraph obs["namespace: observability"]
            PROM[Prometheus]
            GRAF[Grafana]
            LOKI[Loki]
            TEMPO[Tempo]
            AM[AlertManager]
            MS[Metrics Server]
        end

        subgraph demo["namespace: demo"]
            FE[Frontend]
            CART[Cart]
            CHECKOUT[Checkout]
            OTEL[OTel Collector]
            KAFKA[Kafka]
            OTHER[Other Services...]
        end

        subgraph security["Security Layer"]
            RBAC[RBAC Roles]
            SS[Sealed Secrets]
        end
    end

    OTEL -->|"traces (gRPC :4317)"| TEMPO
    OTEL -->|"metrics (HTTP OTLP)"| PROM
    OTEL -->|"logs (HTTP OTLP)"| LOKI
    GRAF -->|query| PROM
    GRAF -->|query| LOKI
    GRAF -->|query| TEMPO
    LC -.->|"mTLS sidecar"| demo
    PROM -->|scrape| linkerd-ns
    PROM -->|scrape| demo
    INGRESS -->|route| obs
    INGRESS -->|route| demo
    INGRESS -->|route| minio-ns

```

## Quick Start

```bash
./scripts/setup.sh   # Install prerequisites (Linux/macOS)
make deploy          # Full deploy: preflight → init → apply (~15 min)
make verify          # Validate everything (run 2-3 min after deploy)
```

Services are accessible via Ingress — no port-forward needed:

| Service | URL | Credentials |
|---------|-----|-------------|
| Grafana | http://grafana.localhost | admin / Obs3rvability!Lab |
| Prometheus | http://prometheus.localhost | — |
| AlertManager | http://alertmanager.localhost | — |
| OTel Demo | http://demo.localhost | — |
| MinIO Console | http://minio.localhost | minioadmin / Min10!Obs3rvLab |

```bash
make credentials     # Read credentials from cluster secrets
make open            # Open Grafana and Demo in browser
```

> See [docs/quickstart.md](docs/quickstart.md) for step-by-step instructions, expected timing, and troubleshooting.

## Observability Stack

### Telemetry Pipeline

All three signal types flow through a single OTel Collector with `memory_limiter → resource → batch` processors:

| Signal | Protocol | Destination | Why This Protocol |
|--------|----------|-------------|-------------------|
| **Traces** | gRPC/OTLP | Tempo `:4317` | High-volume, variable-size payloads benefit from gRPC streaming and protobuf encoding |
| **Metrics** | HTTP/OTLP | Prometheus `:9090/api/v1/otlp` | Prometheus v3.x OTLP receiver is HTTP-only. No gRPC option. |
| **Logs** | HTTP/OTLP | Loki Gateway `:80/otlp` | Loki Gateway is HTTP-based, fronted by nginx |

Key configurations that took careful tuning:
- **Prometheus `promoteResourceAttributes`** (camelCase, not snake_case) — maps OTLP `service.name` to the `service_name` label. Without this, dashboards querying by service return empty.
- **Loki `limits_config.otlp_config`** — enables OTLP resource attribute indexing. Without this, logs arrive but aren't queryable by service.
- **Tempo `memBallastSizeMbs: 0`** — disables the 1024MB default ballast that would OOMKill the container.
- **Explicit pipeline receivers** — Helm deep merge can silently drop receivers from OTel Collector pipelines. All receivers are declared explicitly.

> See [docs/concepts.md](docs/concepts.md) for the full rationale behind each decision, including protocol choices, processor ordering, and dashboard design.

![Logs in Loki via Grafana Explore](docs/screenshots/LokiExplorer.png)

![Distributed Traces in Tempo via Grafana Explore](docs/screenshots/TraceExplorer.png)

### Grafana Dashboards (6)

| Dashboard | Purpose | URL |
|-----------|---------|-----|
| Cluster Health | Node CPU/memory, pod counts, container restarts | http://grafana.localhost/d/cluster-health |
| Application Metrics (RED) | Rate, errors, duration per service (filterable by `service_name`) | http://grafana.localhost/d/application-metrics |
| SLO Tracking | Availability SLI, error budget, latency P99 | http://grafana.localhost/d/slo-tracking |
| Cost Overview | Resource requests vs actual usage, over-provisioning ratio | http://grafana.localhost/d/cost-overview |
| Linkerd Overview | Mesh-wide success rate, request volume | http://grafana.localhost/d/linkerd-overview |
| Linkerd Per-Service | Per-service mTLS status, TCP connections | http://grafana.localhost/d/linkerd-service |

![Cluster Health Dashboard](docs/screenshots/ClusterHealthDash.png)

![Application Metrics (RED Method)](docs/screenshots/ApplicationMetricDash.png)

![SLO Tracking Dashboard](docs/screenshots/SLOTrackingDash.png)

### Alerting

| Alert | Condition | Severity |
|-------|-----------|----------|
| HighErrorRate | >5% errors for 5m | Critical |
| HighLatency | P95 >2s for 5m | Warning |
| PodCrashLooping | Restarts in 15m | Warning |
| PVAlmostFull | >85% usage for 10m | Warning |

AlertManager uses a `null` receiver (alerts visible in UI at http://alertmanager.localhost). In production, replace with Slack, PagerDuty, or webhook — the rules and routing are ready.

![AlertManager UI](docs/screenshots/AlertManagerUI.png)

### SLO/SLI

- **Availability SLI**: `1 - (5xx / total requests)` — target: 99.9%
- **Latency SLI**: P99 request duration
- **Error Budget**: remaining budget as a Prometheus recording rule, visualized in the SLO dashboard

## Service Mesh (Linkerd)

- **mTLS**: Automatic between all meshed services in `demo` namespace (ECDSA P256 certs via Terraform `tls` provider)
- **Traffic Management**: ServiceProfiles for frontend, cart, checkout with per-route retries/timeouts
- **Retry Budgets**: 20% ratio — acts as circuit-breaker equivalent, prevents retry storms
- **Idempotency-Aware**: POST/DELETE routes marked `isRetryable: false`

![Linkerd Overview Dashboard](docs/screenshots/LinkerdOverviewDash.png)

## Security

### RBAC (4 roles)

| Role | Scope | Access |
|------|-------|--------|
| `observability-admin` | Cluster | Full access to observability resources |
| `observability-viewer` | Cluster | Read-only (excludes secrets) |
| `demo-admin` | Namespace (demo) | Full access |
| `demo-viewer` | Namespace (demo) | Read-only |

### Network Policies (10 rules)

Default deny ingress on `observability` and `demo` namespaces. Explicit allow rules for:
- Intra-namespace communication
- OTel Collector → observability backends (Tempo, Prometheus, Loki)
- Prometheus → demo (scraping, restricted to metrics ports)
- Linkerd control plane → all
- Ingress NGINX → observability and demo services

Enforcement is real — Calico CNI replaces kindnet, and the smoke tests verify that pods in the `default` namespace **cannot** reach services in `observability`.

### Secrets Management

Bitnami Sealed Secrets controller in `kube-system`. Encrypt with `kubeseal`, store in git, the controller decrypts inside the cluster.

## Resilience

| Feature | Count | Details |
|---------|-------|---------|
| PodDisruptionBudgets | 8 | Across observability and demo namespaces |
| HorizontalPodAutoscalers | 2 | Frontend + frontend-proxy, CPU 70% target |
| Resource limits | All pods | Explicit requests and limits on every component |

## Terraform Architecture

### Two-Stage Design

```
Stage 1 (cluster/):  cluster-kind → calico → ingress-nginx
Stage 2 (stack/):    minio ─────────────┐
                     service-mesh → observability → sample-app → security
```

Stage 1 uses only the `null` provider. Stage 2 uses `kubernetes`, `helm`, and `tls` providers. Separate root modules with independent state eliminate the two-apply problem — Kubernetes/Helm providers in Stage 2 only initialize after the cluster exists.

### Modules

| Module | Description |
|--------|-------------|
| `cluster-kind` | Kind cluster (3 nodes) + Calico CNI + NGINX Ingress Controller |
| `minio` | MinIO S3-compatible storage for remote state |
| `service-mesh` | Linkerd CRDs, control plane, TLS certificates, dashboards |
| `observability` | Prometheus, Grafana, Loki, Tempo, Metrics Server, dashboards, alerting, SLO |
| `sample-app` | OTel Demo (12+ microservices) with telemetry pipelines, HPAs, PDBs, ServiceProfiles |
| `security` | RBAC roles, NetworkPolicies (Calico), Sealed Secrets |

### Remote State (MinIO)

MinIO provides S3-compatible remote state inside the cluster. First deploy uses local state (chicken-and-egg), then `./scripts/migrate-state.sh` migrates to MinIO using Terraform's partial backend configuration (`backend.s3.hcl`).

![State migration to MinIO](docs/screenshots/minioScriptRunned.png)

## Validation

### Infrastructure Checks (40+)

```bash
make test
```

Validates: cluster health, namespaces, CNI, service mesh, observability stack, demo app, security policies, resilience features, telemetry pipelines, functional health, persistence, and ingress.

### Functional Smoke Tests

```bash
make smoke-test
```

Tests real behavior — not just resource existence:
- HTTP requests to the frontend, Prometheus OTLP metrics with `service_name`
- Loki labels, Tempo readiness, Grafana health
- **AlertManager end-to-end**: verifies Watchdog alert is firing (proves Prometheus → AlertManager pipeline)
- **RBAC enforcement**: `kubectl auth can-i` confirms viewers cannot delete pods or read secrets
- **NetworkPolicy enforcement**: ephemeral pod in `default` namespace confirms it cannot reach `observability` services
- **HPA readiness**: targets show real metrics (not `<unknown>`), replicas within bounds
- MinIO health, PVC status, Ingress connectivity

![make test — Infrastructure Validation (part 1)](docs/screenshots/make_test_part_1.png)

![make test — Infrastructure Validation (part 2)](docs/screenshots/make_test_part_2.png)

![make smoke-test — Functional Smoke Tests (part 1)](docs/screenshots/make_smoke-test_part_1.png)

![make smoke-test — Functional Smoke Tests (part 2)](docs/screenshots/make_smoke-test_part_2.png)

![make evidence — Evidence Capture (part 1)](docs/screenshots/make_evidence_part_1.png)

![make evidence — Evidence Capture (part 2)](docs/screenshots/make_evidence_part_2.png)

![make evidence — Evidence Capture (part 3)](docs/screenshots/make_evidence_part_3.png)

![make evidence — Evidence Capture (part 4)](docs/screenshots/make_evidence_part_4.png)

![make evidence — Evidence Capture (part 5)](docs/screenshots/make_evidence_part_5.png)

![make evidence — Evidence Capture (part 6)](docs/screenshots/make_evidence_part_6.png)

## Adapting for Production Apps

The OTel Demo is a pre-instrumented reference application. For real production services, the observability backend (Prometheus, Loki, Tempo, Grafana) stays the same. What changes:

- **OTel Collector**: Deploy as DaemonSet or sidecar instead of using the demo's embedded Collector
- **SDK configuration**: Set `OTEL_EXPORTER_OTLP_ENDPOINT` and `OTEL_SERVICE_NAME` as env vars — no code changes needed
- **Auto-instrumentation**: The [OTel Operator](https://opentelemetry.io/docs/kubernetes/operator/) can inject SDKs via annotation
- **Additional processors**: `k8sattributes` (pod metadata), `filter` (drop health checks), `tail_sampling` (intelligent trace sampling)

> See [docs/concepts.md](docs/concepts.md#adapting-for-production-applications) for the full production guidance.

## Documentation

| Document | Description |
|----------|-------------|
| [docs/quickstart.md](docs/quickstart.md) | Step-by-step deployment guide with timing and troubleshooting |
| [docs/architecture.md](docs/architecture.md) | Detailed architecture, diagrams, data flows |
| [docs/concepts.md](docs/concepts.md) | Deep dive into every technology choice and rationale |
| [docs/runbook.md](docs/runbook.md) | Operational runbook for diagnosing and resolving issues |

## Makefile Reference

```bash
make deploy          # Full deploy pipeline (preflight → init → apply)
make verify          # Run all validations (test + smoke-test)
make evidence        # Print full cluster evidence to terminal
make status          # Show cluster/pod status
make credentials     # Show service URLs and passwords
make open            # Open services in browser
make destroy         # Destroy everything (requires confirmation)
make fmt             # Format Terraform files
make lint            # Run tflint
```

## Tear Down

```bash
make clean           # Destroy all workloads, then delete the Kind cluster
```
