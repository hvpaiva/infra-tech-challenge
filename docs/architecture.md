# Architecture

Detailed architecture documentation for the Observability Lab.

## System Overview

```mermaid
flowchart TD
    subgraph kind["Kind Cluster — observability-lab"]
        direction TB

        subgraph cp["Control Plane Node"]
            API[API Server]
            ETCD[(etcd)]
            SCHED[Scheduler]
            CM[Controller Manager]
        end

        subgraph workers["Worker Nodes (x2)"]
            W1[worker-1]
            W2[worker-2]
        end

        subgraph calico-ns["CNI: Calico"]
            CALICO[calico-node DaemonSet]
            NP[NetworkPolicy Engine]
        end

        subgraph linkerd-ns["namespace: linkerd"]
            LDEST[linkerd-destination]
            LIDENT[linkerd-identity :8080]
            LPROXY[linkerd-proxy-injector]
        end

        subgraph minio-ns["namespace: minio"]
            MINIO["MinIO :9000 (S3 API)"]
            MINIOC["MinIO Console :9001"]
        end

        subgraph obs["namespace: observability"]
            PROM["Prometheus :9090"]
            GRAF["Grafana :80"]
            LOKI["Loki :3100"]
            LOKIGW["Loki Gateway :80"]
            TEMPO["Tempo :3200 / :4317"]
            AM["AlertManager :9093"]
            MS["Metrics Server (kube-system)"]
        end

        subgraph demo-ns["namespace: demo"]
            FE[Frontend]
            FP["Frontend Proxy :8080"]
            CART[Cart]
            CHECKOUT[Checkout]
            CURRENCY[Currency]
            EMAIL[Email]
            PAYMENT[Payment]
            CATALOG[Product Catalog]
            QUOTE[Quote]
            SHIPPING[Shipping]
            KAFKA[Kafka]
            LOADGEN[Load Generator]
            OTEL["OTel Collector :4317"]
        end

        subgraph sec["Security Layer"]
            RBAC[RBAC Roles]
            NETPOL[NetworkPolicies]
            SS["Sealed Secrets (kube-system)"]
        end
    end

    OTEL -->|"traces gRPC :4317"| TEMPO
    OTEL -->|"metrics HTTP /api/v1/otlp"| PROM
    OTEL -->|"logs HTTP /otlp"| LOKIGW
    GRAF -->|query| PROM
    GRAF -->|query| LOKI
    GRAF -->|query| TEMPO
    LIDENT -.->|"mTLS sidecar injection"| demo-ns
    PROM -->|"scrape /metrics"| linkerd-ns
    PROM -->|"scrape /metrics"| demo-ns

```

## Module Dependency Graph

```mermaid
graph LR
    subgraph Stage1["Stage 1 — Cluster"]
        A[cluster-kind]
    end

    subgraph Stage2["Stage 2 — Stack"]
        B[minio]
        C[service-mesh]
        C --> D[observability]
        D --> E[sample-app]
        E --> F[security]
    end

    Stage1 --> Stage2
```

The project uses a two-stage Terraform architecture with independent root modules and separate state files. Stage 1 creates the Kind cluster, and Stage 2 deploys all workloads. This eliminates the two-apply problem — Kubernetes/Helm providers in Stage 2 only initialize after the cluster exists.

| Module | Stage | Creates | Namespace |
|--------|-------|---------|-----------|
| `cluster-kind` | 1 | Kind cluster (3 nodes), Calico CNI, NGINX Ingress | kube-system |
| `minio` | 2 | MinIO deployment + console | minio |
| `service-mesh` | 2 | Linkerd CRDs, control plane, TLS certs, dashboards | linkerd |
| `observability` | 2 | Prometheus, Grafana, Loki, Tempo, AlertManager, Metrics Server, dashboards, PDBs | observability, kube-system |
| `sample-app` | 2 | OTel Demo (12 microservices), OTel Collector, HPAs, PDBs | demo |
| `security` | 2 | RBAC (4 roles), NetworkPolicies (10), Sealed Secrets | observability, demo, kube-system |

## Telemetry Data Flow

```mermaid
flowchart LR
    subgraph demo["demo namespace"]
        SVC["Microservices<br/>(auto-instrumented)"]
        OTEL["OTel Collector<br/>:4317 gRPC"]
    end

    subgraph obs["observability namespace"]
        TEMPO["Tempo<br/>:4317 gRPC"]
        PROM["Prometheus<br/>:9090 HTTP"]
        LOKI["Loki Gateway<br/>:80 HTTP"]
        GRAF[Grafana]
    end

    SVC -->|"OTLP (all signals)"| OTEL
    OTEL -->|"traces → otlp exporter<br/>gRPC :4317"| TEMPO
    OTEL -->|"metrics → otlphttp exporter<br/>POST /api/v1/otlp"| PROM
    OTEL -->|"logs → otlphttp exporter<br/>POST /otlp"| LOKI

    GRAF -.->|"PromQL queries"| PROM
    GRAF -.->|"LogQL queries"| LOKI
    GRAF -.->|"TraceQL queries"| TEMPO
```

### OTel Collector Processors

The OTel Collector pipeline includes three processors applied to all signals (traces, metrics, logs):

| Processor | Purpose | Configuration |
|-----------|---------|---------------|
| `memory_limiter` | Prevents OOM by dropping data when memory exceeds threshold | 80% limit, 25% spike limit, 5s check interval |
| `resource` | Adds cluster-level metadata to all telemetry | `k8s.cluster.name = "observability-lab"` |
| `batch` | Batches data for efficient export | 8192 batch size, 5s timeout |

Pipeline order: `memory_limiter → resource → batch → exporters`

### OTLP Resource Attribute Promotion

OTLP sends resource attributes (like `service.name`) as metadata separate from the metric/log data. To make these queryable:

- **Prometheus**: `promoteResourceAttributes` (camelCase in Helm) maps `service.name` → `service_name` label
- **Loki**: `limits_config.otlp_config.resource_attributes` maps attributes to index labels

Without this configuration, metrics and logs arrive but are not queryable by service name in dashboards.

### Signal Routing

| Signal | Protocol | Exporter | Destination | Port |
|--------|----------|----------|-------------|------|
| Traces | gRPC/OTLP | `otlp` | `tempo.observability:4317` | 4317 |
| Metrics | HTTP/OTLP | `otlphttp/prometheus` | `kube-prometheus-stack-prometheus.observability:9090/api/v1/otlp` | 9090 |
| Logs | HTTP/OTLP | `otlphttp/loki` | `loki-gateway.observability/otlp` | 80 |

The OTel Collector receives all three signal types from instrumented services via OTLP (gRPC on port 4317) and routes each to its respective backend. Prometheus v3.x natively supports OTLP ingestion via `--web.enable-otlp-receiver`.

## Network Topology

### Calico CNI

Calico replaces the default kindnet CNI to enable NetworkPolicy enforcement. Kind's built-in CNI does not support NetworkPolicies.

- **Pod CIDR**: `192.168.0.0/16`
- **Node-to-node**: VXLAN encapsulation
- **Policy mode**: Calico GlobalNetworkPolicy + Kubernetes NetworkPolicy

### NetworkPolicy Rules (10 total)

```
┌─────────────────────────────────────────────────────┐
│                  observability namespace (5)        │
│                                                     │
│  DEFAULT DENY INGRESS                               │
│  ✓ Allow intra-namespace (obs ↔ obs)                │
│  ✓ Allow from demo OTel Collector                   │
│     → Tempo :4317, Prometheus :9090,                │
│       Loki :80, Tempo :3200                         │
│  ✓ Allow from Linkerd control plane                 │
│  ✓ Allow from Ingress NGINX                         │
│     → Grafana :80/:3000, Prometheus :9090,          │
│       AlertManager :9093                            │
│                                                     │
├─────────────────────────────────────────────────────┤
│                  demo namespace (5)                 │
│                                                     │
│  DEFAULT DENY INGRESS                               │
│  ✓ Allow intra-namespace (demo ↔ demo)              │
│  ✓ Allow from Prometheus (scraping :8080, :9090,    │
│     :9464, :4191)                                   │
│  ✓ Allow from Linkerd control plane                 │
│  ✓ Allow from Ingress NGINX                         │
│     → Frontend Proxy :8080                          │
│                                                     │
└─────────────────────────────────────────────────────┘
```

## Security Model

### Layer 1 — Network (Calico NetworkPolicies)

Default deny ingress on both `observability` and `demo` namespaces. Only explicitly allowed traffic flows through. See the NetworkPolicy rules above.

### Layer 2 — Transport (Linkerd mTLS)

All pods in the `demo` namespace are automatically injected with Linkerd proxy sidecars. Pod-to-pod traffic is encrypted with mutual TLS using certificates generated by Terraform's `tls` provider (ECDSA P256, 8760h validity).

### Layer 3 — Access Control (RBAC)

| Role | Type | Scope | Permissions |
|------|------|-------|-------------|
| `observability-admin` | ClusterRole | Cluster-wide | Full access to observability resources |
| `observability-viewer` | ClusterRole | Cluster-wide | Read-only (get, list, watch) |
| `demo-admin` | Role | demo namespace | Full access to demo resources |
| `demo-viewer` | Role | demo namespace | Read-only (get, list, watch) |

Each role has a corresponding ServiceAccount and RoleBinding/ClusterRoleBinding.

### Layer 4 — Secrets (Sealed Secrets)

Bitnami Sealed Secrets controller runs in `kube-system`. Secrets can be encrypted client-side with `kubeseal` and safely stored in version control.

## Resilience

### PodDisruptionBudgets (8 total)

**Observability namespace** (4 PDBs):
- `prometheus-pdb` — minAvailable: 1
- `grafana-pdb` — minAvailable: 1
- `loki-pdb` — minAvailable: 1
- `tempo-pdb` — minAvailable: 1

**Demo namespace** (4 PDBs):
- `frontend-pdb` — minAvailable: 1
- `frontend-proxy-pdb` — minAvailable: 1
- `checkout-pdb` — minAvailable: 1
- `cart-pdb` — minAvailable: 1

### HorizontalPodAutoscalers (2 total)

| HPA | Target | Min | Max | Metric |
|-----|--------|-----|-----|--------|
| `frontend-hpa` | otel-demo-frontend | 1 | 3 | CPU 70% |
| `frontend-proxy-hpa` | otel-demo-frontend-proxy | 1 | 3 | CPU 70% |

Metrics Server is deployed in `kube-system` to provide the Metrics API required by HPAs.

### Resource Limits

All OTel Demo components have explicit resource requests and limits configured to prevent noisy-neighbor issues and enable accurate cost/capacity dashboards.

## Alerting & SLOs

### Alert Rules

| Alert | Condition | For | Severity |
|-------|-----------|-----|----------|
| `HighErrorRate` | Error rate > 5% | 5m | Critical |
| `HighLatency` | P95 latency > 2s | 5m | Warning |
| `PodCrashLooping` | Restarts > 0 | 15m | Warning |
| `PersistentVolumeAlmostFull` | PV > 85% used | 10m | Warning |

### SLO Recording Rules

| Rule | Expression |
|------|------------|
| `sli:availability:ratio` | `1 - (rate of 5xx / rate of total requests)` |
| `sli:latency_p99:seconds` | P99 request duration histogram |
| `slo:error_budget:remaining` | `1 - ((1 - sli:availability) / (1 - 0.999))` |

SLO target: **99.9% availability**. The error budget dashboard in Grafana shows remaining budget over a rolling window.

![Alerts firing in Prometheus](screenshots/AlertsInPrometheus.png)

![AlertManager UI](screenshots/AlertManagerUI.png)

![AlertManager Dashboard in Grafana](screenshots/AlertManagerDash.png)

## Grafana Dashboards

Six pre-configured dashboards auto-discovered via sidecar (`grafana_dashboard: "1"` label):

| Dashboard | UID | Source Module | Description |
|-----------|-----|---------------|-------------|
| Cluster Health | `cluster-health` | observability | Node CPU/memory/disk, pod counts, restarts |
| Application Metrics | `application-metrics` | observability | RED method per service (rate, errors, duration) |
| SLO Tracking | `slo-tracking` | observability | Availability SLI, error budget, latency P99 |
| Cost Overview | `cost-overview` | observability | Resource requests vs actual, over-provisioning ratio |
| Linkerd Overview | `linkerd-overview` | service-mesh | Mesh-wide success rate, request volume, latency |
| Linkerd Service | `linkerd-service` | service-mesh | Per-service mTLS status, TCP connections |

![Cluster Health](screenshots/ClusterHealthDash.png)

![Application Metrics (RED)](screenshots/ApplicationMetricDash.png)

![SLO Tracking](screenshots/SLOTrackingDash.png)

![Cost Overview](screenshots/CostOverviewDash.png)

![Linkerd Overview](screenshots/LinkerdOverviewDash.png)

![Linkerd Per-Service](screenshots/LinkerdPreServiceDash.png)

![CoreDNS Dashboard](screenshots/CoreDNSDash.png)

## Design Decisions

| Decision | Chosen | Alternative | Rationale |
|----------|--------|-------------|-----------|
| Terraform stages | **Two-stage** | Single root module | Separates cluster (Stage 1) and workloads (Stage 2), eliminates two-apply problem |
| Cluster runtime | **Kind** | k3s, minikube | Native Docker integration, multi-node support, CI/CD friendly |
| CNI | **Calico** | kindnet, Cilium | Required for NetworkPolicy enforcement; kindnet has no policy support |
| Service mesh | **Linkerd** | Istio, Consul Connect | ~200MB vs ~2GB footprint, simpler ops, CNCF graduated |
| Metrics | **Prometheus v3.x** | Mimir, VictoriaMetrics | Native OTLP receiver, kube-prometheus-stack maturity |
| Logs | **Loki (SingleBinary)** | Elasticsearch, Loki distributed | Sufficient for local dev, minimal resource usage |
| Traces | **Tempo** | Jaeger, Zipkin | Native OTLP support, Grafana integration, no external DB |
| Telemetry protocol | **OTLP everywhere** | Mixed protocols | Unified pipeline, single collector config |
| Remote state | **MinIO** | Local state, S3 | S3-compatible without cloud dependency |
| Secrets | **Sealed Secrets** | Vault, SOPS | Lightweight, Kubernetes-native, git-friendly |
| IaC | **Terraform** | Pulumi, Helm-only | Declarative, dependency graph, state management |

## Ingress

NGINX Ingress Controller is deployed via the Kind-optimized manifest. The control-plane node is configured with `extraPortMappings` (80→80, 443→443) and the `ingress-ready=true` label.

| Host | Backend | Namespace |
|------|---------|-----------|
| `grafana.localhost` | kube-prometheus-stack-grafana:80 | observability |
| `prometheus.localhost` | kube-prometheus-stack-prometheus:9090 | observability |
| `alertmanager.localhost` | kube-prometheus-stack-alertmanager:9093 | observability |
| `demo.localhost` | frontend-proxy:8080 | demo |
| `minio.localhost` | minio-console:9001 | minio |

Port-forward targets remain available as fallback via `make ports`.

## Persistent Volumes

| PVC | Namespace | Size | Purpose |
|-----|-----------|------|---------|
| Loki storage | observability | 10Gi | Log data (TSDB + chunks) |
| MinIO storage | minio | 5Gi | S3-compatible object storage for Terraform state |

Kind uses the `standard` StorageClass with `rancher.io/local-path` provisioner. PVCs are automatically bound on creation.

## Self-Healing and Resilience

Kubernetes provides built-in self-healing:

- **ReplicaSets**: Automatically restart failed pods to maintain desired replica count
- **Liveness probes**: Helm charts include default health checks; unhealthy pods are restarted
- **Readiness probes**: Pods not serving traffic are removed from Service endpoints

Additional resilience features:

- **PDBs (8 total)**: Protect critical services during voluntary disruptions (node drain, cluster upgrade)
- **HPAs (2 total)**: Auto-scale frontend and frontend-proxy based on CPU utilization (70% target)
- **Resource limits**: All components have explicit CPU/memory limits to prevent noisy-neighbor issues
- **Retry budgets**: Linkerd ServiceProfiles limit retries to 20% of traffic, preventing retry storms

## Traffic Management

ServiceProfiles provide per-route traffic policies via Linkerd:

| Service | Routes | Retry Policy | Timeout |
|---------|--------|-------------|---------|
| frontend | GET /, GET /api/*, POST /api/cart | GETs retryable, POSTs not | 5-10s |
| cart | GET, POST, DELETE /api/cart | Only GETs retryable | 5-10s |
| checkout | POST /api/checkout | Not retryable (financial) | 30s |

**Retry budget**: 20% ratio, 10 min retries/sec, 10s TTL. This acts as a circuit-breaker equivalent — when the retry budget is exhausted, Linkerd stops retrying and fails fast.

**Canary deployments**: Require the SMI TrafficSplit CRD or [Flagger](https://flagger.app/), which are not included in Linkerd edge releases. Documented as future work.

**Known limitation**: ServiceProfiles are applied via `null_resource` + `kubectl apply` because the Terraform `kubernetes_manifest` provider requires CRDs to exist at plan time. Since Linkerd CRDs are installed in the same Terraform pipeline, this creates a circular dependency. The `manifest_sha` trigger ensures changes are detected, but Terraform does not track the actual Kubernetes resource state. To detect drift, run: `kubectl get serviceprofile -n demo`.

## Resource Requirements

Estimated resource usage for the full stack:

| Component | CPU Request | Memory Request |
|-----------|------------|----------------|
| Kind cluster (3 nodes) | — | — |
| Calico CNI | ~100m/node | ~128Mi/node |
| Linkerd control plane | ~200m | ~200Mi |
| Linkerd proxies (sidecars) | ~10m/pod | ~20Mi/pod |
| Prometheus | ~200m | ~512Mi |
| Grafana | ~100m | ~256Mi |
| Loki | ~100m | ~256Mi |
| Tempo | ~100m | ~256Mi |
| AlertManager | ~50m | ~64Mi |
| OTel Demo (all services) | ~1000m | ~2Gi |
| MinIO | ~100m | ~256Mi |
| Sealed Secrets | ~50m | ~64Mi |
| **Total estimate** | **~2-3 CPU cores** | **~4-5 GB RAM** |

Recommended host machine: 4+ CPU cores, 8+ GB RAM, 20+ GB disk (for Docker images).

## Remote State Backend (MinIO)

MinIO provides a local S3-compatible storage backend for Terraform state, demonstrating the production pattern of remote state without cloud dependencies.

### State Migration Flow

```
┌──────────────────┐     ┌──────────────────┐     ┌──────────────────┐
│  1. Initial      │     │  2. Deploy       │     │  3. Migrate      │
│  make deploy     │────▶│  MinIO runs      │────▶│  migrate-state.sh│
│  (local state)   │     │  in cluster      │     │  (remote state)  │
└──────────────────┘     └──────────────────┘     └──────────────────┘
```

1. First deploy uses local state files (`terraform.tfstate` on disk)
2. MinIO is deployed as part of the stack, creating the `terraform-state` bucket
3. `migrate-state.sh` automates: port-forward → activate backend → `terraform init -backend-config=backend.s3.hcl -migrate-state`

### Partial Backend Configuration

Terraform backend blocks do not support variables or dynamic values. The project uses **partial backend configuration** — the standard Terraform pattern for separating backend type from credentials:

- `backend.tf` — starts empty (local state). The migration script appends `terraform { backend "s3" {} }`
- `backend.s3.hcl` — contains all S3 configuration (bucket, key, endpoint, credentials)

## Known Limitations

| Limitation | Context | Workaround |
|-----------|---------|------------|
| ServiceProfiles via `null_resource` | Terraform `kubernetes_manifest` requires CRDs at plan time | Use `kubectl get serviceprofile -n demo` to detect drift |
| Loki log service names | Some OTel demo services have immature log SDK bridges | Query `{service_name!=""}` to see which services emit OTLP logs |
| MinIO backend requires manual migration | Chicken-and-egg: MinIO deployed by Terraform | Use `./scripts/migrate-state.sh` after initial deploy |
