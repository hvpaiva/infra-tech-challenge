resource "kubernetes_namespace" "demo" {
  metadata {
    name = "demo"
    annotations = {
      "linkerd.io/inject" = "enabled"
    }
  }
}

resource "helm_release" "otel_demo" {
  name       = "otel-demo"
  repository = "https://open-telemetry.github.io/opentelemetry-helm-charts"
  chart      = "opentelemetry-demo"

  namespace = kubernetes_namespace.demo.metadata[0].name

  timeout = 600
  wait    = false

  values = [yamlencode({
    grafana    = { enabled = false }
    prometheus = { enabled = false }
    jaeger     = { enabled = false }
    opensearch = { enabled = false }

    components = {
      frontend = {
        resources = {
          requests = { cpu = "100m", memory = "128Mi" }
          limits   = { cpu = "500m", memory = "250Mi" }
        }
      }

      frontend-proxy = {
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "200m", memory = "64Mi" }
        }
      }

      cart = {
        resources = {
          requests = { cpu = "50m", memory = "64Mi" }
          limits   = { cpu = "200m", memory = "256Mi" }
        }
      }

      checkout = {
        resources = {
          requests = { cpu = "50m", memory = "64Mi" }
          limits   = { cpu = "200m", memory = "256Mi" }
        }
      }

      currency = {
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }

      email = {
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }

      payment = {
        resources = {
          requests = { cpu = "50m", memory = "64Mi" }
          limits   = { cpu = "200m", memory = "256Mi" }
        }
      }

      product-catalog = {
        resources = {
          requests = { cpu = "50m", memory = "64Mi" }
          limits   = { cpu = "200m", memory = "256Mi" }
        }
      }

      quote = {
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }

      shipping = {
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }

      kafka = {
        enabled = true
        resources = {
          requests = { cpu = "100m", memory = "512Mi" }
          limits   = { memory = "1Gi" }
        }
      }

      load-generator = {
        resources = {
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { cpu = "500m", memory = "1Gi" }
        }
      }

      image-provider = {
        enabled = true
        resources = {
          requests = { cpu = "50m", memory = "32Mi" }
          limits   = { cpu = "100m", memory = "64Mi" }
        }
      }

      # Meu PC não dá conta de rodar todos os componentes :(
      flagd           = { enabled = false }
      recommendation  = { enabled = false }
      product-reviews = { enabled = false }
      ad              = { enabled = false }
      fraud-detection = { enabled = false }
      accounting      = { enabled = false }
      llm             = { enabled = false }
    }

    opentelemetry-collector = {
      config = {
        processors = {
          memory_limiter = {
            check_interval         = "5s"
            limit_percentage       = 80
            spike_limit_percentage = 25
          }
          resource = {
            attributes = [
              {
                key    = "k8s.cluster.name"
                value  = "observability-lab"
                action = "upsert"
              },
            ]
          }
          batch = {
            send_batch_size = 8192
            timeout         = "5s"
          }
        }

        exporters = {
          otlp = {
            endpoint = "tempo.observability.svc.cluster.local:4317"
            tls = {
              insecure = true
            }
          }
          "otlphttp/prometheus" = {
            endpoint = "http://kube-prometheus-stack-prometheus.observability.svc.cluster.local:9090/api/v1/otlp"
            tls = {
              insecure = true
            }
          }
          "otlphttp/loki" = {
            endpoint = "http://loki-gateway.observability.svc.cluster.local/otlp"
          }
        }

        # Receivers e pipelines definidos explicitamente para evitar perda
        # por merge parcial do Helm. Sem receivers explícitos, o deep merge
        # pode omitir o receiver otlp, fazendo o Collector só exportar
        # seus próprios logs internos (com service.name = "unknown_service").
        service = {
          pipelines = {
            traces = {
              receivers  = ["otlp"]
              processors = ["memory_limiter", "resource", "batch"]
              exporters  = ["otlp", "debug", "spanmetrics"]
            }
            metrics = {
              receivers  = ["otlp", "spanmetrics"]
              processors = ["memory_limiter", "resource", "batch"]
              exporters  = ["otlphttp/prometheus", "debug"]
            }
            logs = {
              receivers  = ["otlp"]
              processors = ["memory_limiter", "resource", "batch"]
              exporters  = ["otlphttp/loki", "debug"]
            }
          }
        }
      }
    }
  })]
}
