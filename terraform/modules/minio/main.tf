resource "kubernetes_namespace" "minio" {
  metadata {
    name = "minio"
  }
}

resource "helm_release" "minio" {
  name       = "minio"
  repository = "https://charts.min.io/"
  chart      = "minio"

  namespace = kubernetes_namespace.minio.metadata[0].name

  timeout = 600

  values = [yamlencode({
    mode     = "standalone"
    replicas = 1

    persistence = {
      enabled = true
      size    = "5Gi"
    }

    resources = {
      requests = {
        cpu    = "50m"
        memory = "256Mi"
      }
      limits = {
        memory = "512Mi"
      }
    }

    rootUser     = var.minio_root_user
    rootPassword = var.minio_root_password

    # Console (web UI) — expõe porta 9001 como serviço separado
    consoleService = {
      type = "ClusterIP"
      port = 9001
    }

    buckets = [
      {
        name   = "terraform-state"
        policy = "none"
        purge  = false
      },
    ]
  })]
}
