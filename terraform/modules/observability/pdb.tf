# PodDisruptionBudgets — garantir disponibilidade mínima durante manutenção

resource "kubernetes_pod_disruption_budget_v1" "prometheus" {
  metadata {
    name      = "prometheus-pdb"
    namespace = "observability"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/name" = "prometheus"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "grafana" {
  metadata {
    name      = "grafana-pdb"
    namespace = "observability"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/name" = "grafana"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "loki" {
  metadata {
    name      = "loki-pdb"
    namespace = "observability"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/name" = "loki"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "tempo" {
  metadata {
    name      = "tempo-pdb"
    namespace = "observability"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/name" = "tempo"
      }
    }
  }
}
