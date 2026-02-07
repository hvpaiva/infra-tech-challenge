# PodDisruptionBudgets para serviços críticos da aplicação demo

resource "kubernetes_pod_disruption_budget_v1" "frontend" {
  metadata {
    name      = "frontend-pdb"
    namespace = "demo"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/component" = "frontend"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "frontend_proxy" {
  metadata {
    name      = "frontend-proxy-pdb"
    namespace = "demo"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/component" = "frontend-proxy"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "checkout" {
  metadata {
    name      = "checkout-pdb"
    namespace = "demo"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/component" = "checkout"
      }
    }
  }
}

resource "kubernetes_pod_disruption_budget_v1" "cart" {
  metadata {
    name      = "cart-pdb"
    namespace = "demo"
  }
  spec {
    min_available = "1"
    selector {
      match_labels = {
        "app.kubernetes.io/component" = "cart"
      }
    }
  }
}
