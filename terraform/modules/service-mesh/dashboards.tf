# Dashboards do Linkerd provisionados via ConfigMap + sidecar do Grafana

resource "kubernetes_config_map" "dashboard_linkerd_overview" {
  metadata {
    name      = "grafana-dashboard-linkerd-overview"
    namespace = kubernetes_namespace.linkerd.metadata[0].name
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "linkerd-overview.json" = file("${path.module}/dashboards/linkerd-overview.json")
  }
}

resource "kubernetes_config_map" "dashboard_linkerd_service" {
  metadata {
    name      = "grafana-dashboard-linkerd-service"
    namespace = kubernetes_namespace.linkerd.metadata[0].name
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "linkerd-service.json" = file("${path.module}/dashboards/linkerd-service.json")
  }
}
