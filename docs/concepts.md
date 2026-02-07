# Concepts and Design Decisions

This document explains the key technologies and the rationale behind each choice. For each decision: **what it is**, **why it was chosen**, and **what the alternatives are**.

---

## Observability Architecture — Deep Dive

### The Three Pillars and Why All Three Matter

Observability is built on three complementary signal types, each answering different questions:

| Signal | Answers | Example |
|--------|---------|---------|
| **Metrics** | "Is the system healthy? What are the trends?" | Error rate is 2.3%, P99 latency is 450ms |
| **Logs** | "What exactly happened? In what order?" | `[ERROR] payment failed: card declined for order #1234` |
| **Traces** | "Where did the request go? Where was the bottleneck?" | checkout → payment (120ms) → shipping (340ms) → email (50ms) |

A system with only metrics knows *that* something is wrong. Add logs, and you know *what* went wrong. Add traces, and you know *where* in the distributed call chain the failure occurred. All three are implemented here with a unified pipeline.

### Why OTLP Everywhere (Not Mixed Protocols)

Traditional observability stacks use different protocols per signal:
- Metrics: Prometheus scrape (pull-based HTTP `/metrics`)
- Logs: Fluentd/syslog (push-based, various formats)
- Traces: Zipkin/Jaeger proprietary formats

The stack uses **OTLP (OpenTelemetry Protocol) for all three signals**. The rationale:

1. **Single SDK, single configuration**: Applications configure one OTLP endpoint (`OTEL_EXPORTER_OTLP_ENDPOINT`) and all signals flow through it. No separate metrics library, logging framework, or tracing SDK.

2. **Correlated signals**: OTLP carries `trace_id` and `span_id` across all signals. In Grafana, you can click a log line to jump to the corresponding trace, or click a metric spike to see the traces that caused it. This correlation is automatic because all signals share the same resource attributes.

3. **Single pipeline**: The OTel Collector receives all signals on one port (4317 gRPC), processes them through shared processors, and routes to the appropriate backend. One config, one deployment, three signal types.

4. **Vendor independence**: OTLP is a CNCF standard. Switching from Tempo to Jaeger, or Loki to Elasticsearch, requires changing only the exporter config — no application changes.

### Why gRPC for Traces but HTTP for Metrics and Logs

The OTel Collector uses different transport protocols per signal:

| Signal | Protocol | Exporter | Why |
|--------|----------|----------|-----|
| Traces | **gRPC** | `otlp` → Tempo:4317 | Traces are high-volume, variable-size payloads (a single trace can span dozens of services). gRPC's streaming and binary protobuf encoding minimize latency and bandwidth. Tempo's primary ingestion endpoint is gRPC. |
| Metrics | **HTTP** | `otlphttp/prometheus` → Prometheus:9090/api/v1/otlp | Prometheus v3.x exposes its OTLP receiver as an HTTP endpoint. There is no gRPC OTLP option for Prometheus. HTTP also makes debugging easier (curl-friendly). |
| Logs | **HTTP** | `otlphttp/loki` → Loki Gateway:80/otlp | Loki's OTLP endpoint is HTTP-based, fronted by an nginx gateway that handles routing and load balancing. The gateway does not speak gRPC. |

The `otlphttp` exporter auto-appends `/v1/metrics`, `/v1/logs`, or `/v1/traces` to the configured endpoint. This is why the Loki endpoint is `http://loki-gateway/otlp` (not `/otlp/v1/logs`).

### OTel Collector — The Central Router

The OTel Collector is the single point through which all telemetry flows. It runs as a sidecar-adjacent deployment in the `demo` namespace.

```
┌─────────────────────────────────────────────────────┐
│                  OTel Collector                     │
│                                                     │
│  Receivers:      otlp (gRPC :4317)                  │
│                                                     │
│  Processors:     memory_limiter → resource → batch  │
│                                                     │
│  Exporters:      otlp           → Tempo             │
│                  otlphttp/prom  → Prometheus        │
│                  otlphttp/loki  → Loki              │
│                  debug          → stdout (diag)     │
│                  spanmetrics    → internal metrics  │
└─────────────────────────────────────────────────────┘
```

**Why these processors, in this order:**

1. **`memory_limiter` (first)**: Drops telemetry when memory exceeds 80% of the limit. This is a safety valve — without it, a traffic spike can OOMKill the Collector, causing total data loss for all signals. It must be first so it can reject data before other processors buffer it.

2. **`resource` (second)**: Adds `k8s.cluster.name = "observability-lab"` to all telemetry. This enriches data with cluster identity, useful when querying across multiple clusters. Uses `upsert` to avoid overwriting if already set by the SDK.

3. **`batch` (last)**: Groups telemetry into batches of 8192 items with a 5s flush timeout. Batching reduces the number of HTTP/gRPC calls to backends, improving throughput by 10-50x compared to sending each item individually. It must be last so it batches after all other processing.

**Why `spanmetrics` exporter**: Generates RED metrics (Rate, Errors, Duration) directly from trace spans. This provides application-level metrics even for services that don't emit their own metrics. The generated metrics feed into Prometheus via the metrics pipeline's `spanmetrics` receiver.

### Resource Attribute Promotion — The Critical Configuration

OTLP separates resource attributes (metadata about the source: service name, namespace, pod) from the signal data (the actual metric value, log line, or trace span). Backends must be explicitly configured to index these resource attributes:

**Prometheus** — `promoteResourceAttributes`:
```yaml
prometheusSpec:
  otlp:
    promoteResourceAttributes:   # MUST be camelCase (not snake_case)
      - service.name             # → becomes service_name label
      - service.namespace
      - service.instance.id
      - k8s.namespace.name
```
Without this, metrics arrive in Prometheus but have no `service_name` label. Dashboards querying `{service_name="frontend"}` return empty. This was one of the most critical configuration issues found during development — the Prometheus Helm chart expects camelCase (`promoteResourceAttributes`), but the underlying Prometheus config uses snake_case (`promote_resource_attributes`).

**Loki** — `limits_config.otlp_config`:
```yaml
limits_config:
  otlp_config:
    resource_attributes:
      ignore_defaults: false    # Use built-in list (includes service.name)
```
With `ignore_defaults: false`, Loki uses its built-in mapping that includes `service.name` → `service_name` as an indexed label. Without this, logs are stored but not queryable by service.

### Prometheus v3.x — Why Not Remote Write?

Prior to Prometheus v3.x, sending OTLP metrics to Prometheus required either:
- A **remote-write adapter** that translated OTLP to Prometheus remote-write format
- **Prometheus Agent** mode with remote write to a Mimir/Thanos backend

Prometheus v3.x added a native OTLP HTTP receiver (`--web.enable-otlp-receiver`), eliminating the adapter. This reduces the architecture by one component, reduces latency (no translation), and is the direction the Prometheus project is investing in.

The kube-prometheus-stack Helm chart (v58+) supports this via `prometheusSpec.additionalArgs`. The OTLP endpoint is at `/api/v1/otlp`, which accepts protobuf-encoded OTLP over HTTP POST.

### Loki SingleBinary — Why Not Distributed Mode?

Loki has three deployment modes:

| Mode | Components | Use Case |
|------|-----------|----------|
| **SingleBinary** | All-in-one process | Development, small-scale |
| **Simple Scalable** | Read + Write + Backend | Medium scale |
| **Distributed** | 10+ microservices | Large-scale production |

SingleBinary was chosen because:
- A single replica is sufficient for a local lab with one load generator
- `replication_factor: 1` avoids the "at least 2 live replicas" error that distributed mode requires
- Memory footprint is ~256MB vs ~2GB for distributed mode
- The OTLP, query, and storage paths are identical across modes — upgrading to distributed mode is a configuration change, not a rewrite

**Storage architecture**: Loki uses TSDB (Time Series Database) schema v13 with filesystem storage. The Helm chart's default configuration leaks S3 storage settings even when `object_store: filesystem` is set. All storage settings are explicitly overridden to prevent the chart from injecting S3 defaults that cause startup failures.

### Tempo — Why Disable Memory Ballast?

Tempo's Helm chart sets `-mem-ballast-size-mbs=1024` by default. Memory ballast is a Go technique that pre-allocates a large byte array to reduce GC pressure. However:

- The ballast (1024MB) alone exceeds typical memory limits for a local lab
- Go's garbage collector since Go 1.19 has `GOMEMLIMIT` which achieves the same effect without pre-allocation
- When `memory limit < ballast`, the container is immediately OOMKilled

Setting `memBallastSizeMbs: 0` disables ballast. With a 1Gi memory limit, Tempo runs stably.

---

## Grafana Dashboards — Design Rationale

### Dashboard Design Philosophy

Each dashboard serves a specific observability purpose, following the progression:
1. **Is the infrastructure healthy?** → Cluster Health
2. **How are the applications performing?** → Application Metrics (RED)
3. **Are the reliability targets being met?** → SLO Tracking
4. **Is the cluster over- or under-provisioned?** → Cost Overview
5. **Is the service mesh healthy?** → Linkerd Overview / Per-Service

### Cluster Health Dashboard

**Purpose**: Infrastructure-level health for the platform team.

**Panels**:
- Node CPU/Memory/Disk utilization — answers "are more nodes needed?"
- Pod counts by status — answers "are pods healthy across the cluster?"
- Container restarts — answers "are there stability issues?"

**Why these metrics**: These are the first things an SRE checks during an incident. If node resources are exhausted, all application metrics become unreliable.

### Application Metrics (RED Method) Dashboard

**Purpose**: Application-level performance using the RED method.

The RED method (Rate, Errors, Duration) was created by Tom Wilkie at Grafana Labs as a simplification of Google's Four Golden Signals. It focuses on what matters most to users:

| Signal | What It Measures | Why It Matters |
|--------|-----------------|----------------|
| **Rate** | Requests per second by service | Traffic volume, usage patterns |
| **Errors** | 5xx response percentage | User-facing failures |
| **Duration** | P50/P95/P99 latency | User experience quality |

**Template variable**: The dashboard includes a `service_name` multi-select dropdown (with "All" option) that filters all panels. This uses `label_values(http_server_request_duration_seconds_count, service_name)` to dynamically discover services from Prometheus.

**Why P50/P95/P99 (not just P99)**: P50 shows the median experience (what most users see). P95 shows the experience of the "unlucky" users. P99 shows the worst case. Comparing all three reveals whether latency issues affect all users or just a tail.

**Why 5xx-only error rate**: 4xx errors (400 Bad Request, 404 Not Found) are client errors and don't indicate system problems. Only 5xx errors represent server-side failures that the system should prevent.

### SLO Tracking Dashboard

**Purpose**: Reliability engineering — are the SLO targets being met?

**Recording rules** (pre-computed in Prometheus):
- `sli:availability:ratio` — `1 - (rate of 5xx / rate of total)`
- `sli:latency_p99:seconds` — P99 request duration
- `slo:error_budget:remaining` — `1 - ((1 - actual) / (1 - target))`

**SLO target: 99.9% (three nines)**:
- 99.9% availability = ~8.76 hours of downtime per year
- Error budget: when this reaches 0, all non-critical deployments should freeze

**Why recording rules (not raw queries)**: Recording rules pre-compute the SLI values at regular intervals. This has two benefits: (1) dashboard queries are instant because they read pre-computed values, (2) the SLI values are consistent across all consumers (dashboards, alerts, API).

**Why SLO is system-wide (not per-service)**: SLOs represent the user's experience of the entire system. A checkout failure is a system failure, regardless of which microservice caused it. Per-service SLIs are useful for root cause analysis but the SLO itself is aggregate.

### Cost Overview Dashboard

**Purpose**: Capacity planning — is the cluster over-provisioned?

**Panels**:
- CPU/Memory requests vs actual usage
- Over-provisioning ratio (requests / actual)
- Cluster utilization percentage

**Why this matters**: In a lab, over-provisioning is a minor concern. But in production, the same queries reveal whether you're paying for unused capacity. The patterns learned here transfer directly to production cost optimization.

### Linkerd Dashboards (2)

**Linkerd Overview**: Mesh-wide success rate, request volume, and latency. This is the "10,000-foot view" of the service mesh.

**Linkerd Per-Service**: Per-service mTLS status, TCP connections, and latency breakdown. This helps identify which specific service is degrading mesh-wide metrics.

---

## Alerting Design — Why These Rules

### Alert Philosophy

Alerts should fire for conditions that:
1. **Require human action** — no auto-recoverable issues
2. **Indicate real user impact** — not just "something changed"
3. **Are actionable** — the responder knows what to investigate

| Alert | Condition | Why This Threshold |
|-------|-----------|-------------------|
| **HighErrorRate** | >5% for 5m | 5% sustained errors means 1 in 20 users is failing. The 5m duration avoids firing on brief spikes. |
| **HighLatency** | P95 >2s for 5m | 2s is the threshold where users perceive "something is slow". P95 (not P99) catches issues affecting a meaningful portion of users. |
| **PodCrashLooping** | Restarts >0 for 15m | A single restart is normal. 15 minutes of continuous restarting means the pod is fundamentally broken. |
| **PVAlmostFull** | >85% for 10m | At 85%, there's enough time to expand storage before data loss. Below 85% is normal growth. |

### Why Null Receiver (Not Slack/PagerDuty)

AlertManager uses a `null` receiver that discards alerts silently. This is deliberate:
- In a local lab, there's no Slack workspace or PagerDuty account to configure
- Alerts are still visible in the AlertManager UI at `http://alertmanager.localhost`
- The Prometheus rules engine still evaluates all rules (you can see firing alerts in the Prometheus Alerts tab)
- In production, replace `null` with a real receiver — the rules and routing are ready

### Watchdog Alert — Pipeline Healthcheck

The kube-prometheus-stack includes a `Watchdog` alert that fires continuously. This is intentional — if Watchdog stops firing, it means the Prometheus → AlertManager pipeline is broken. The smoke tests verify Watchdog is active as an end-to-end pipeline check.

---

## Protocol and Transport Decisions

### Why Ingress (Not Port-Forward)

Port-forward is commonly used in local Kubernetes development, but it has significant limitations:

| Aspect | Port-Forward | Ingress |
|--------|-------------|---------|
| Stability | Drops after timeout or error | Persistent until pod restart |
| Connections | Single connection per forward | Full HTTP multiplexing |
| URLs | `localhost:3000`, `localhost:9090` | `grafana.localhost`, `prometheus.localhost` |
| Production parity | Does not exist in production | Same pattern as production |
| Multiple services | Requires multiple terminal windows | Single Ingress controller |

The NGINX Ingress Controller with Kind's `extraPortMappings` (80, 443) provides stable, named URLs that match production patterns. Port-forward remains available as a fallback via `make ports`.

### Why Linkerd Over Istio (Detailed)

Both are CNCF service meshes providing mTLS, traffic management, and observability. The choice is driven by the lab's constraints:

| Aspect | Linkerd | Istio |
|--------|---------|-------|
| Memory footprint | ~200MB total | ~2GB total |
| Control plane pods | 3 (destination, identity, proxy-injector) | 1 (istiod) but heavier |
| Proxy | linkerd2-proxy (Rust, ~10MB/pod) | Envoy (C++, ~40MB/pod) |
| Configuration | ServiceProfiles (1 CRD) | 10+ CRDs (VirtualService, DestinationRule, etc.) |
| mTLS | On by default, zero config | Requires PeerAuthentication policy |
| CNCF status | Graduated | Graduated |

For a lab running on a developer laptop with 8GB RAM, Linkerd's ~200MB overhead vs Istio's ~2GB is the deciding factor. Linkerd's simpler CRD model also means fewer things to configure and fewer things that can break.

### Why Calico (Not Cilium)

Both provide NetworkPolicy enforcement. Calico was chosen because:
- **Proven with Kind**: Calico has well-documented Kind support and is tested in Kubernetes' own CI
- **Standard API**: Uses Kubernetes-native NetworkPolicy API (Cilium extends it with CiliumNetworkPolicy)
- **Lower complexity**: Calico uses iptables/IPVS which are well-understood; Cilium uses eBPF which adds kernel version requirements
- **Production adoption**: Calico is the most widely deployed CNI in production Kubernetes

---

## Kind — Local Kubernetes Cluster

**What**: [Kind](https://kind.sigs.k8s.io/) (Kubernetes IN Docker) runs a multi-node Kubernetes cluster inside Docker containers. Each "node" is a Docker container running the Kubernetes components.

**Why Kind over alternatives**:
- **Multi-node support**: Runs 1 control-plane + 2 worker nodes, simulating a real cluster topology
- **Native Docker integration**: Uses Docker's networking and storage, no separate VM
- **CI/CD friendly**: Used extensively in Kubernetes' own CI; starts in ~30 seconds
- **Ingress support**: Official kind-optimized NGINX Ingress manifests available

**Alternatives considered**:
- **k3s**: Lighter but single-binary, designed for production edge — overkill for a lab
- **minikube**: VM-based, slower startup, less flexible multi-node configuration

## Calico CNI — Network Policy Enforcement

**What**: [Calico](https://www.tigera.io/project-calico/) is a Container Network Interface (CNI) plugin that provides networking and NetworkPolicy enforcement for Kubernetes.

**Why Calico over kindnet**:
- **NetworkPolicy enforcement**: kindnet (Kind's default CNI) does **not** implement Kubernetes NetworkPolicy — creating NetworkPolicy resources with kindnet has no effect
- **Production-realistic**: Calico is used in production clusters (GKE, EKS, AKS options)
- **Fine-grained control**: Supports both Kubernetes NetworkPolicy and Calico GlobalNetworkPolicy

**Configuration**: Kind is configured with `disableDefaultCNI: true` and `podSubnet: "192.168.0.0/16"`. Calico is installed after cluster creation via `kubectl apply`.

## Linkerd — Service Mesh

**What**: [Linkerd](https://linkerd.io/) is a CNCF graduated service mesh that adds mutual TLS (mTLS), observability, and reliability features to Kubernetes services through sidecar proxies.

**What Linkerd provides**:
- **mTLS**: Automatic encryption between all pods in the `demo` namespace via ECDSA P256 certificates generated by Terraform's `tls` provider (8760h validity)
- **Traffic management**: ServiceProfiles with per-route retries, timeouts, and retry budgets
- **Observability**: Prometheus metrics from the Linkerd proxy (success rate, latency, request volume)

**Limitations**:
- **No TrafficSplit CRD**: Linkerd edge releases don't bundle the SMI TrafficSplit CRD. Canary deployments require [Flagger](https://flagger.app/) or manual CRD installation
- **Circuit breaking**: Linkerd uses retry budgets as the equivalent mechanism — `retryBudget` limits total retries per second

## Sealed Secrets — Secret Management

**What**: [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets) is a Kubernetes operator that encrypts secrets so they can be safely stored in version control.

**How it works**:
1. Install the controller in the cluster (done by Terraform)
2. Use `kubeseal` CLI to encrypt a Secret into a SealedSecret
3. Store the SealedSecret YAML in git
4. The controller decrypts it inside the cluster

**Example usage**:
```bash
# Create a regular secret
kubectl create secret generic my-secret --from-literal=password=supersecret --dry-run=client -o yaml > secret.yaml

# Encrypt it with kubeseal
kubeseal --format yaml < secret.yaml > sealed-secret.yaml

# Apply the sealed secret (controller decrypts it)
kubectl apply -f sealed-secret.yaml
```

**Why Sealed Secrets over Vault**:
- Much lighter footprint for a local lab
- Kubernetes-native (CRD-based)
- Git-friendly workflow (encrypted secrets in version control)

## OTel Demo — Why Not a Custom Application?

**What**: The [OpenTelemetry Demo](https://opentelemetry.io/docs/demo/) is a microservices application that simulates an e-commerce store. It includes 12+ services written in different languages, all instrumented with OpenTelemetry.

**Why OTel Demo**:
- **Pre-instrumented**: Every service emits traces, metrics, and logs via OTLP — no manual instrumentation needed
- **Realistic architecture**: Multiple services, async messaging (Kafka), and inter-service dependencies
- **Load generator included**: Automatically generates realistic traffic patterns
- **Community standard**: Used as the reference application by the OpenTelemetry project

**What it generates**:
- **Traces**: Distributed traces spanning multiple services (e.g., checkout → payment → shipping)
- **Metrics**: HTTP request duration histograms (`http_server_request_duration_seconds`), error counts, per-service RED metrics
- **Logs**: Structured logs with trace correlation from all services

**Known log behavior**: The OTel demo services' log maturity varies by language SDK. Some services (Go, Java, .NET) have full OTLP log bridging; others (Node.js, Python) may emit logs to stdout that are not captured by the OTLP pipeline. Viewing logs in Loki with `{service_name!=""}` shows which services successfully emit OTLP logs.

## NetworkPolicies — Network Security

**What**: Kubernetes NetworkPolicies are firewall rules that control which pods can communicate with each other.

**Security model**:
1. **Default deny ingress** on `observability` and `demo` namespaces — no traffic in unless explicitly allowed
2. **Allow intra-namespace** — pods within the same namespace can talk to each other
3. **Allow OTel Collector → observability** — the Collector in `demo` needs to reach Tempo, Prometheus, and Loki
4. **Allow Prometheus → demo** — for scraping metrics
5. **Allow Linkerd → all** — the control plane needs access for sidecar management
6. **Allow Ingress NGINX → services** — for HTTP routing

**Enforcement**: Requires Calico CNI. Kind's default kindnet does **not** enforce NetworkPolicies. The smoke tests verify enforcement by launching a pod in the `default` namespace and confirming it cannot reach services in `observability`.

## SLOs and SLIs — Service Level Objectives

**What**: SLOs define reliability targets for services. SLIs (Service Level Indicators) are the metrics that track compliance.

**Implementation**:
- **Availability SLI**: `1 - (rate of 5xx errors / rate of total requests)` — measures what percentage of requests succeed
- **Latency SLI**: P99 request duration — measures the worst-case user experience
- **SLO Target**: 99.9% availability
- **Error Budget**: `1 - ((1 - actual) / (1 - target))` — shows how much downtime budget remains

These are implemented as Prometheus recording rules and visualized in the SLO Tracking Grafana dashboard.

---

## MinIO — Remote State Backend

### The Chicken-and-Egg Problem

Terraform state must be stored somewhere. In a cloud environment, you'd use S3 or GCS. In this local lab, MinIO provides S3-compatible storage — but MinIO itself is deployed by Terraform.

**The circular dependency**:
1. Terraform needs a state backend to track resources
2. The state backend (MinIO) is a resource that Terraform deploys
3. You can't use MinIO as backend before it exists

**Solution — Two-phase approach**:
1. **Initial deploy**: Use local state (`terraform.tfstate` on disk)
2. **After MinIO is running**: Migrate state to MinIO via `./scripts/migrate-state.sh`

### Why This Approach Is Acceptable

- In production, the state backend (S3, GCS) exists before the application infrastructure — there's no chicken-and-egg problem
- MinIO exists here to demonstrate the S3 backend pattern, not because local state is insufficient
- The migration script automates the entire process (port-forward, uncomment backend, `terraform init -migrate-state`)

### Backend Configuration — Partial Backend Config

Terraform backend blocks cannot use variables, interpolations, or any dynamic values. The standard production pattern is **partial backend configuration**: the `.tf` file declares the backend type with an empty block, and a separate `.hcl` file provides the actual values.

```
backend.tf          → terraform { backend "s3" {} }     # Added by migrate-state.sh
backend.s3.hcl      → bucket, key, credentials, etc.    # Always present, versioned
```

The migration script appends the `backend "s3" {}` block to `backend.tf` and runs:

```bash
terraform init -backend-config=backend.s3.hcl -migrate-state
```

**Why the backend block is absent by default**: If the backend is active but MinIO isn't running, `terraform init` fails — blocking all operations. The block is only added when migration is explicitly requested.

**In production**, credentials would not be in the `.hcl` file. Instead, they'd come from environment variables (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`) or a CI/CD secrets manager. For a local MinIO, committing the `.hcl` is acceptable.

## Terraform — Infrastructure as Code

**Why Terraform**:
- **Declarative**: Define desired state, Terraform figures out the plan
- **Dependency graph**: `depends_on` ensures modules deploy in order
- **State management**: Tracks what exists and what needs to change
- **Provider ecosystem**: Kubernetes, Helm, and TLS providers handle all resources

**Best practices applied**:
- `yamlencode()` for Helm values instead of heredoc strings (validates structure at plan time)
- Sensitive variables for passwords (`sensitive = true`)
- Modular architecture with explicit dependency chain
- PEM certificates via `set` blocks (not heredoc) to avoid indentation issues

## Two-Stage Architecture

**What**: The Terraform configuration is split into two independent root modules (stages), each with its own state file:
- **Stage 1 (`cluster/`)**: Creates the Kind cluster with Calico CNI and NGINX Ingress. Uses only the `null` provider.
- **Stage 2 (`stack/`)**: Deploys all workloads (MinIO, Linkerd, observability stack, OTel Demo, security). Uses `kubernetes`, `helm`, and `tls` providers.

**Why two stages**:
- **Eliminates the two-apply problem**: In a single-root-module design, the `kubernetes` and `helm` providers initialize during `terraform plan` — before the cluster exists. This causes the first `terraform apply` to fail. With two stages, the providers in Stage 2 only initialize after Stage 1 has already created the cluster.
- **Mirrors production patterns**: In real-world infrastructure, cluster provisioning and workload deployment are typically separate concerns with different lifecycles, permissions, and state files.
- **Independent lifecycle management**: The cluster can be recreated without affecting workload state, and vice versa.

**How it works**:
```
make apply-cluster   # Stage 1: creates Kind cluster (null provider only)
make apply-stack     # Stage 2: deploys workloads (kubernetes/helm providers)
```

The `make apply` target runs both stages sequentially. Destruction is reversed: `make destroy` removes workloads first (Stage 2), then deletes the cluster (Stage 1).

---

## Adapting for Production Applications

The OTel Demo is a pre-instrumented reference application. When replacing it with real production services, a few things change:

### OTel Collector: Shared vs Sidecar

The OTel Demo ships its own embedded Collector in the `demo` namespace. For production services, there are two approaches:

| Approach | When to Use |
|----------|------------|
| **Shared Collector (DaemonSet)** | Multi-tenant cluster, many services. One Collector per node, lower total resource usage. |
| **Sidecar Collector** | Per-service control over pipelines, sampling, and processing. Higher resource cost but better isolation. |

In either case, the observability backend (Prometheus, Loki, Tempo) stays the same — only the Collector deployment model changes. The `observability` module in this project provides the backends; a production app would deploy its own Collector (DaemonSet or sidecar) pointing to the same endpoints.

### Application SDK Configuration

Each service needs the OpenTelemetry SDK configured to export via OTLP. Typically, this is done via environment variables (no code changes):

```yaml
env:
  - name: OTEL_EXPORTER_OTLP_ENDPOINT
    value: "http://otel-collector.observability:4317"
  - name: OTEL_SERVICE_NAME
    value: "my-service"
  - name: OTEL_RESOURCE_ATTRIBUTES
    value: "service.namespace=production,k8s.cluster.name=observability-lab"
```

For auto-instrumentation (Java, .NET, Python, Node.js), the [OpenTelemetry Operator](https://opentelemetry.io/docs/kubernetes/operator/) can inject the SDK automatically via a CRD annotation — no code or Dockerfile changes required.

### Additional Processors

Production Collectors typically need extra processors beyond the `memory_limiter → resource → batch` chain used here:

| Processor | Purpose |
|-----------|---------|
| `k8sattributes` | Enriches telemetry with pod name, node, namespace, labels from the Kubernetes API |
| `filter` | Drops noisy or low-value spans/logs (e.g., health checks, readiness probes) |
| `tail_sampling` | Samples traces intelligently — keep 100% of errors, sample 10% of success |
| `transform` | Rename attributes, drop sensitive fields, normalize values |

### What Stays the Same

The entire observability backend is production-ready as-is:
- **Prometheus** with OTLP ingestion and `promoteResourceAttributes`
- **Loki** with OTLP log ingestion (switch to distributed mode for higher throughput)
- **Tempo** with gRPC OTLP ingestion (switch to distributed mode for retention)
- **Grafana dashboards** — RED metrics work with any OTLP-instrumented service
- **Alert rules** — thresholds may need tuning, but the structure is correct
- **NetworkPolicies** — add allow rules for new namespaces
- **RBAC** — extend roles for new teams/namespaces

The main difference is scale: SingleBinary Loki becomes Simple Scalable, local Tempo gets an object store backend, and Prometheus may be replaced by Mimir or Thanos for long-term retention.
