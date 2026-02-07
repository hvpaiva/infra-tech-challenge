resource "kubernetes_namespace" "observability" {
  metadata {
    name = "observability"
  }
}

# Metrics Server — necessário para HPA funcionar no Kind
resource "helm_release" "metrics_server" {
  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"

  namespace = "kube-system"
  timeout   = 300

  values = [yamlencode({
    args = ["--kubelet-insecure-tls"]

    resources = {
      requests = {
        cpu    = "50m"
        memory = "64Mi"
      }
      limits = {
        memory = "128Mi"
      }
    }
  })]
}

resource "helm_release" "kube_prometheus_stack" {
  name       = "kube-prometheus-stack"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"

  namespace = kubernetes_namespace.observability.metadata[0].name

  create_namespace = false
  timeout          = 1200

  values = [yamlencode({
    # Habilitar receiver OTLP no Prometheus para receber métricas do OTel Collector
    prometheus = {
      prometheusSpec = {
        additionalArgs = [
          {
            name  = "web.enable-otlp-receiver"
            value = ""
          }
        ]

        # Promover resource attributes do OTLP para labels do Prometheus
        # Sem isso, métricas OTLP chegam mas service_name fica vazio nos dashboards
        # NOTA: O Helm chart do kube-prometheus-stack espera camelCase (não snake_case)
        otlp = {
          promoteResourceAttributes = [
            "service.name",
            "service.namespace",
            "service.instance.id",
            "k8s.namespace.name",
          ]
        }

        resources = {
          requests = {
            cpu    = "200m"
            memory = "512Mi"
          }
          limits = {
            memory = "1Gi"
          }
        }

        # Scrape configs para Linkerd
        additionalScrapeConfigs = [
          {
            job_name = "linkerd-controller"
            kubernetes_sd_configs = [
              {
                role = "pod"
                namespaces = {
                  names = ["linkerd"]
                }
              }
            ]
            relabel_configs = [
              {
                source_labels = ["__meta_kubernetes_pod_container_port_name"]
                action        = "keep"
                regex         = "admin-http"
              },
              {
                source_labels = ["__meta_kubernetes_pod_label_linkerd_io_control_plane_component"]
                action        = "replace"
                target_label  = "component"
              },
            ]
          },
          {
            job_name = "linkerd-proxy"
            kubernetes_sd_configs = [
              {
                role = "pod"
              }
            ]
            relabel_configs = [
              {
                source_labels = ["__meta_kubernetes_pod_container_name"]
                action        = "keep"
                regex         = "linkerd-proxy"
              },
              {
                source_labels = ["__meta_kubernetes_pod_container_port_name"]
                action        = "keep"
                regex         = "linkerd-admin"
              },
              {
                source_labels = ["__meta_kubernetes_namespace"]
                action        = "replace"
                target_label  = "namespace"
              },
              {
                source_labels = ["__meta_kubernetes_pod_name"]
                action        = "replace"
                target_label  = "pod"
              },
              {
                source_labels = ["__meta_kubernetes_pod_label_linkerd_io_proxy_job"]
                action        = "replace"
                target_label  = "k8s_job"
              },
              {
                action = "labeldrop"
                regex  = "__meta_kubernetes_pod_label_linkerd_io_proxy_job"
              },
            ]
          },
        ]
      }
    }

    # Configuração do AlertManager
    alertmanager = {
      alertmanagerSpec = {
        resources = {
          requests = {
            cpu    = "50m"
            memory = "64Mi"
          }
          limits = {
            memory = "128Mi"
          }
        }
      }
      config = {
        route = {
          receiver        = "null"
          group_wait      = "30s"
          group_interval  = "5m"
          repeat_interval = "4h"
          # Em produção, substituir "null" por Slack/PagerDuty/webhook real.
          # O receiver "null" descarta alertas silenciosamente mas permite
          # avaliar rules e visualizar alerts na UI do AlertManager.
        }
        receivers = [
          { name = "null" },
        ]
      }
    }

    # Regras de alerta customizadas e SLO recording rules
    additionalPrometheusRulesMap = {
      custom-application-alerts = {
        groups = [
          {
            name = "application-alerts"
            rules = [
              {
                alert = "HighErrorRate"
                expr  = "sum(rate(http_server_request_duration_seconds_count{http_response_status_code=~\"5..\"}[5m])) / sum(rate(http_server_request_duration_seconds_count[5m])) > 0.05"
                "for" = "5m"
                labels = {
                  severity = "critical"
                }
                annotations = {
                  summary     = "Taxa de erro alta detectada (> 5%)"
                  description = "A taxa de erro da aplicação está acima de 5%."
                }
              },
              {
                alert = "HighLatency"
                expr  = "histogram_quantile(0.95, sum(rate(http_server_request_duration_seconds_bucket[5m])) by (le)) > 2"
                "for" = "5m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary = "Latência P95 alta detectada (> 2s)"
                }
              },
              {
                alert = "PodCrashLooping"
                expr  = "rate(kube_pod_container_status_restarts_total{namespace=~\"demo|observability\"}[15m]) > 0"
                "for" = "15m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary = "Pod está em crash loop"
                }
              },
              {
                alert = "PersistentVolumeAlmostFull"
                expr  = "kubelet_volume_stats_used_bytes / kubelet_volume_stats_capacity_bytes > 0.85"
                "for" = "10m"
                labels = {
                  severity = "warning"
                }
                annotations = {
                  summary = "Persistent Volume está > 85% cheio"
                }
              },
            ]
          },
        ]
      }
      slo-recording-rules = {
        groups = [
          {
            name = "slo-recording-rules"
            rules = [
              {
                record = "sli:availability:ratio"
                expr   = "1 - (sum(rate(http_server_request_duration_seconds_count{http_response_status_code=~\"5..\"}[5m])) or vector(0)) / (sum(rate(http_server_request_duration_seconds_count[5m])) > 0)"
              },
              {
                record = "sli:latency_p99:seconds"
                expr   = "histogram_quantile(0.99, sum(rate(http_server_request_duration_seconds_bucket[5m])) by (le))"
              },
              {
                record = "slo:error_budget:remaining"
                expr   = "clamp_min(1 - ((1 - sli:availability:ratio) / (1 - 0.999)), 0)"
              },
            ]
          },
        ]
      }
    }

    grafana = {
      adminUser     = var.grafana_admin_user
      adminPassword = var.grafana_admin_password

      resources = {
        requests = {
          cpu    = "100m"
          memory = "128Mi"
        }
        limits = {
          memory = "256Mi"
        }
      }

      sidecar = {
        dashboards = {
          enabled         = true
          searchNamespace = "ALL"
        }
      }

      additionalDataSources = [
        {
          name      = "Loki"
          type      = "loki"
          access    = "proxy"
          url       = "http://loki-gateway.observability.svc.cluster.local"
          isDefault = false
        },
        {
          name   = "Tempo"
          type   = "tempo"
          access = "proxy"
          url    = "http://tempo.observability.svc.cluster.local:3200"
          jsonData = {
            httpMethod = "GET"
          }
        },
      ]
    }
  })]
}

resource "helm_release" "loki" {
  name       = "loki"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "loki"

  namespace = kubernetes_namespace.observability.metadata[0].name

  timeout = 900

  values = [yamlencode({
    deploymentMode = "SingleBinary"

    loki = {
      auth_enabled = false

      commonConfig = {
        replication_factor = 1
        path_prefix        = "/var/loki"
      }

      # Configuração OTLP — mapear resource attributes para labels de índice do Loki.
      # Sem isso, logs OTLP chegam mas service_name fica incorreto nas queries.
      limits_config = {
        allow_structured_metadata = true
        otlp_config = {
          resource_attributes = {
            ignore_defaults = false
          }
        }
      }

      # Forçar filesystem storage — sobrescrever defaults de S3 que o Helm chart injeta
      storage = {
        type = "filesystem"
        filesystem = {
          chunks_directory = "/var/loki/chunks"
          rules_directory  = "/var/loki/rules"
        }
        bucketNames = {
          chunks = "chunks"
          ruler  = "ruler"
          admin  = "admin"
        }
      }

      schemaConfig = {
        configs = [
          {
            from         = "2024-01-01"
            store        = "tsdb"
            object_store = "filesystem"
            schema       = "v13"
            index = {
              prefix = "index_"
              period = "24h"
            }
          },
        ]
      }

      # Desabilitar storage_config S3 que o chart injeta por padrão
      storage_config = {
        filesystem = {
          directory = "/var/loki/chunks"
        }
        tsdb_shipper = {
          active_index_directory = "/var/loki/tsdb-index"
          cache_location         = "/var/loki/tsdb-cache"
        }
      }
    }

    singleBinary = {
      replicas = 1
      resources = {
        requests = {
          cpu    = "100m"
          memory = "256Mi"
        }
        limits = {
          memory = "512Mi"
        }
      }
    }

    backend = { replicas = 0 }
    read    = { replicas = 0 }
    write   = { replicas = 0 }

    persistence = {
      enabled = true
      size    = "10Gi"
    }
  })]
}

resource "helm_release" "tempo" {
  name       = "tempo"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "tempo"

  namespace = kubernetes_namespace.observability.metadata[0].name

  timeout = 600

  values = [yamlencode({
    tempo = {
      # Desabilitar ballast para evitar OOMKill (chart padrão seta 1024MB)
      memBallastSizeMbs = 0

      resources = {
        requests = {
          cpu    = "100m"
          memory = "256Mi"
        }
        limits = {
          memory = "1Gi"
        }
      }
    }
  })]
}
