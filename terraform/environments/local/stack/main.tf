# --- MinIO para remote state S3-compatible ---
module "minio" {
  source = "../../../modules/minio"

  minio_root_password = var.minio_root_password
}

# --- Service Mesh (Linkerd) — mTLS entre serviços ---
module "service_mesh" {
  source = "../../../modules/service-mesh"
}

# --- Stack de Observabilidade (Prometheus, Grafana, Loki, Tempo) ---
module "observability" {
  source = "../../../modules/observability"

  grafana_admin_password = var.grafana_admin_password

  depends_on = [module.service_mesh]
}

# --- Aplicação Demo (OpenTelemetry Demo) ---
module "sample_app" {
  source = "../../../modules/sample-app"

  depends_on = [module.observability]
}

# --- Security (RBAC, NetworkPolicies, Sealed Secrets) ---
module "security" {
  source = "../../../modules/security"

  observability_namespace = module.observability.namespace
  demo_namespace          = module.sample_app.namespace

  depends_on = [module.observability, module.sample_app]
}
