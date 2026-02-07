# Ingress — acesso ao console do MinIO via minio.localhost

resource "kubernetes_ingress_v1" "minio_console" {
  metadata {
    name      = "minio-console-ingress"
    namespace = kubernetes_namespace.minio.metadata[0].name
  }

  spec {
    ingress_class_name = "nginx"

    rule {
      host = "minio.localhost"
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = "minio-console"
              port {
                number = 9001
              }
            }
          }
        }
      }
    }
  }
}
