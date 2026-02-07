# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Observability Lab — a local Kubernetes observability stack managed entirely with Terraform. Deploys a Kind cluster with Calico CNI, NGINX Ingress Controller, Linkerd service mesh, Prometheus, Grafana, Loki, Tempo, and an OpenTelemetry demo application. Includes RBAC, NetworkPolicies, Sealed Secrets, and MinIO for remote state.

## Commands

All operations can be run via Makefile from the project root:

```bash
make preflight       # Check prerequisites
make deploy          # Full deploy: preflight + init + apply
make init            # Init both stages
make init-cluster    # Init cluster stage only
make init-stack      # Init stack stage only
make plan            # Plan both stages
make plan-cluster    # Plan cluster stage only
make plan-stack      # Plan stack stage only
make apply           # Apply both stages (cluster then stack)
make apply-cluster   # Apply cluster stage only
make apply-stack     # Apply stack stage only
make destroy         # Destroy both stages (stack then cluster)
make destroy-stack   # Destroy stack stage only
make destroy-cluster # Destroy cluster stage only
make test            # Run validation suite (40+ checks)
make smoke-test      # Run functional smoke tests
make verify          # Run all validations (test + smoke-test)
make evidence        # Print full cluster evidence to terminal
make fmt             # Format Terraform files
make fmt-check       # Check formatting (CI)
make lint            # Run tflint
make status          # Show cluster/pod status
make credentials     # Show service URLs and passwords
make open            # Open services in browser
make ports           # Port-forward fallback
```

Or run Terraform directly:

```bash
cd terraform/environments/local/cluster && terraform init && terraform apply
cd ../stack && terraform init && terraform apply
```

Prerequisites: `terraform` (>= 1.5), `kind`, `docker`, `kubectl`. Run `make preflight` to verify, or `./scripts/setup.sh` to install them.

## Architecture

Two-stage Terraform deployment with six modules:

**Stage 1 — Cluster** (`terraform/environments/local/cluster/`):
```
cluster-kind → calico → ingress-nginx
```

**Stage 2 — Stack** (`terraform/environments/local/stack/`):
```
minio ─────────────┐
service-mesh → observability → sample-app → security
```

1. **cluster-kind** — Creates a Kind cluster (`observability-lab`) with 1 control-plane + 2 worker nodes. Installs Calico CNI for NetworkPolicy enforcement. Installs NGINX Ingress Controller with extraPortMappings (80, 443).

2. **minio** — Deploys MinIO (standalone) into the `minio` namespace for S3-compatible remote state backend. Includes Ingress at `minio.localhost`.

3. **service-mesh** — Deploys Linkerd into the `linkerd` namespace:
   - TLS certificates generated via Terraform `tls` provider
   - CRDs + control plane via Helm
   - Grafana dashboards for Linkerd metrics

4. **observability** — Deploys into the `observability` namespace via Helm:
   - **kube-prometheus-stack** (Prometheus + Grafana + AlertManager) — Grafana pre-configured with Loki and Tempo datasources, OTLP receiver enabled with `promoteResourceAttributes`, Linkerd scrape configs
   - **Loki** — SingleBinary deployment mode, filesystem storage, TSDB schema v13, OTLP config with `limits_config`
   - **Tempo** — Single-instance configuration
   - **Metrics Server** — Required for HPA (deployed in kube-system)
   - **Custom dashboards**: Cluster Health, Application Metrics (RED), SLO Tracking, Cost Overview
   - **AlertManager rules**: HighErrorRate, HighLatency, PodCrashLooping, PVAlmostFull (null receiver — alerts visible in UI)
   - **SLO recording rules**: availability SLI, latency P99, error budget
   - **Ingress**: grafana.localhost, prometheus.localhost, alertmanager.localhost

5. **sample-app** — Deploys the OpenTelemetry Demo into the `demo` namespace (meshed with Linkerd):
   - **Traces** → Tempo at `tempo.observability.svc.cluster.local:4317` (gRPC/OTLP)
   - **Metrics** → Prometheus at `kube-prometheus-stack-prometheus.observability.svc.cluster.local:9090/api/v1/otlp` (HTTP/OTLP)
   - **Logs** → Loki at `loki-gateway.observability.svc.cluster.local/otlp` (HTTP/OTLP)
   - **OTel Collector processors**: memory_limiter, resource (k8s.cluster.name), batch
   - HPAs for frontend and frontend-proxy
   - PDBs for critical services
   - ServiceProfiles for frontend, cart, checkout (per-route retries/timeouts)
   - Resource limits on all components
   - **Ingress**: demo.localhost

6. **security** — RBAC, NetworkPolicies, Sealed Secrets:
   - ClusterRoles: `observability-admin`, `observability-viewer`
   - Roles: `demo-admin`, `demo-viewer`
   - Default deny + allow rules for inter-namespace communication (10 policies)
   - Allow Ingress NGINX → observability and demo
   - Sealed Secrets controller in kube-system

## Key Design Decisions

- **Two-stage Terraform**: Cluster (Stage 1) and workloads (Stage 2) are separate root modules with independent state. This eliminates the two-apply problem — Kubernetes/Helm providers in Stage 2 only initialize after the cluster exists.
- Providers (Kubernetes, Helm, TLS) use local kubeconfig at `~/.kube/config`.
- Calico CNI replaces kindnet for real NetworkPolicy enforcement.
- NGINX Ingress Controller eliminates need for port-forward (`*.localhost` routing).
- Linkerd chosen over Istio for lower resource footprint (~200MB vs ~2GB).
- Prometheus v3.x OTLP receiver enabled via `--web.enable-otlp-receiver`.
- Prometheus `promoteResourceAttributes` maps `service.name` → `service_name` label.
- Loki `limits_config.otlp_config` maps OTLP resource attributes to index labels.
- Loki SingleBinary mode with `replication_factor: 1` for local use.
- OTel Collector includes `memory_limiter`, `resource`, and `batch` processors.
- The OTel demo disables its bundled Grafana, Prometheus, and Jaeger.
- All Helm values use `yamlencode()` (not heredoc) per HashiCorp best practices.
- MinIO provides S3-compatible remote state (migration via `scripts/migrate-state.sh`).
- AlertManager uses `null` receiver (alerts visible in UI, not forwarded).
- Comments in the observability module are in Portuguese.

## Service Endpoints (via Ingress)

| Service | URL | Internal DNS |
|---------|-----|-------------|
| Grafana | http://grafana.localhost | `kube-prometheus-stack-grafana.observability.svc.cluster.local:80` |
| Prometheus | http://prometheus.localhost | `kube-prometheus-stack-prometheus.observability.svc.cluster.local:9090` |
| AlertManager | http://alertmanager.localhost | `kube-prometheus-stack-alertmanager.observability.svc.cluster.local:9093` |
| Loki | — | `loki-gateway.observability.svc.cluster.local:80` |
| Tempo | — | `tempo.observability.svc.cluster.local:3200` (HTTP), `:4317` (gRPC) |
| OTel Demo | http://demo.localhost | `frontend-proxy.demo.svc.cluster.local:8080` |
| MinIO | http://minio.localhost | `minio.minio.svc.cluster.local:9000` |
| Linkerd | — | `linkerd-identity.linkerd.svc.cluster.local:8080` |

## Module Layout

```
terraform/
  environments/
    local/
      cluster/              # Stage 1 — Cluster infrastructure
        main.tf             # Module declaration (cluster-kind)
        providers.tf        # Only null provider (no kubernetes/helm)
        variables.tf        # cluster_name
        terraform.tfvars    # cluster_name = "observability-lab"
        outputs.tf          # cluster_name output
        backend.tf          # S3 backend declaration (activated by migrate-state.sh)
      backend.s3.hcl      # Partial backend config for MinIO S3
      stack/                # Stage 2 — Workloads
        main.tf             # 5 modules: minio, service-mesh, observability, sample-app, security
        providers.tf        # null, kubernetes, helm, tls providers
        variables.tf        # grafana_admin_password, minio_root_password
        terraform.tfvars    # (defaults are sufficient)
        backend.tf          # S3 backend declaration (activated by migrate-state.sh)
        backend.s3.hcl      # Partial backend config for MinIO S3
  modules/
    cluster-kind/       # Kind cluster lifecycle (create/destroy) + Calico CNI + NGINX Ingress
    minio/              # MinIO S3-compatible storage + Ingress
    service-mesh/       # Linkerd control plane, TLS certs, dashboards
    observability/      # Prometheus, Grafana, Loki, Tempo, dashboards, alerting, SLO, Ingress
    sample-app/         # OpenTelemetry Demo, HPAs, PDBs, ServiceProfiles, Ingress
    security/           # RBAC, NetworkPolicies, Sealed Secrets
scripts/
  preflight.sh          # Prerequisites check
  setup.sh              # Install prerequisites on clean machine
  validate.sh           # Infrastructure validation (40+ checks)
  smoke-test.sh         # Functional smoke tests (data flow validation)
  migrate-state.sh      # Migrate Terraform state to MinIO (both stages)
docs/
  architecture.md       # Detailed architecture documentation
  quickstart.md         # Step-by-step deployment guide
  concepts.md           # Technology choices and rationale
  runbook.md            # Operational runbook for diagnosing issues
  screenshots/          # Grafana/demo screenshots (user-added)
Makefile                # Simplified operations (make deploy, make test, etc.)
.editorconfig           # Editor settings (UTF-8, 2-space indent)
.tflint.hcl             # TFLint configuration
.pre-commit-config.yaml # Pre-commit hooks
```

## Development Workflow

1. **Setup**: `./scripts/setup.sh` — install prerequisites on clean machine
2. **Preflight**: `make preflight` — verify tools are installed
3. **Deploy**: `make deploy` — full pipeline (preflight → init → apply)
4. **Verify**: `make verify` — run all validations (test + smoke-test), wait 2-3 min after deploy
5. **Evidence**: `make evidence` — print full cluster evidence to terminal
6. **Format**: `make fmt` — auto-format Terraform files
7. **Lint**: `make lint` — run tflint on all modules
8. **Access**: `make credentials` — show URLs and passwords
9. **Browse**: `make open` — open services in browser
10. **Teardown**: `make clean` — destroy everything (stack first, then cluster)
