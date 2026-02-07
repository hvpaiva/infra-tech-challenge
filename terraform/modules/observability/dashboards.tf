# Dashboards customizados provisionados via ConfigMap + sidecar do Grafana

resource "kubernetes_config_map" "dashboard_cluster_health" {
  metadata {
    name      = "grafana-dashboard-cluster-health"
    namespace = "observability"
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "cluster-health.json" = file("${path.module}/dashboards/cluster-health.json")
  }
}

resource "kubernetes_config_map" "dashboard_app_metrics" {
  metadata {
    name      = "grafana-dashboard-app-metrics"
    namespace = "observability"
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "application-metrics.json" = file("${path.module}/dashboards/application-metrics.json")
  }
}

resource "kubernetes_config_map" "dashboard_slo_tracking" {
  metadata {
    name      = "grafana-dashboard-slo-tracking"
    namespace = "observability"
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "slo-tracking.json" = file("${path.module}/dashboards/slo-tracking.json")
  }
}

resource "kubernetes_config_map" "dashboard_cost_overview" {
  metadata {
    name      = "grafana-dashboard-cost-overview"
    namespace = "observability"
    labels = {
      grafana_dashboard = "1"
    }
  }
  data = {
    "cost-overview.json" = file("${path.module}/dashboards/cost-overview.json")
  }
}
