# Ingress — acesso ao frontend do OTel Demo via demo.localhost

resource "kubernetes_ingress_v1" "demo_frontend" {
  metadata {
    name      = "demo-frontend-ingress"
    namespace = kubernetes_namespace.demo.metadata[0].name
  }

  spec {
    ingress_class_name = "nginx"

    rule {
      host = "demo.localhost"
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = "frontend-proxy"
              port {
                number = 8080
              }
            }
          }
        }
      }
    }
  }
}
