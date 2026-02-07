# NetworkPolicies — controle de tráfego entre namespaces (enforcement via Calico)

# --- Default Deny Ingress ---

resource "kubernetes_network_policy" "deny_all_ingress_observability" {
  metadata {
    name      = "default-deny-ingress"
    namespace = var.observability_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
  }
}

resource "kubernetes_network_policy" "deny_all_ingress_demo" {
  metadata {
    name      = "default-deny-ingress"
    namespace = var.demo_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
  }
}

# --- Allow: comunicação intra-namespace (observability) ---

resource "kubernetes_network_policy" "allow_intra_observability" {
  metadata {
    name      = "allow-intra-namespace"
    namespace = var.observability_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.observability_namespace
          }
        }
      }
    }
  }
}

# --- Allow: comunicação intra-namespace (demo) ---

resource "kubernetes_network_policy" "allow_intra_demo" {
  metadata {
    name      = "allow-intra-namespace"
    namespace = var.demo_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.demo_namespace
          }
        }
      }
    }
  }
}

# --- Allow: OTel Collector (demo) → observability (Tempo, Prometheus, Loki) ---

resource "kubernetes_network_policy" "allow_otel_to_observability" {
  metadata {
    name      = "allow-otel-collector-ingress"
    namespace = var.observability_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.demo_namespace
          }
        }
      }
      ports {
        port     = "4317"
        protocol = "TCP"
      }
      ports {
        port     = "9090"
        protocol = "TCP"
      }
      ports {
        port     = "8080"
        protocol = "TCP"
      }
      ports {
        port     = "3200"
        protocol = "TCP"
      }
    }
  }
}

# --- Allow: Prometheus → demo (scraping de métricas em portas específicas) ---

resource "kubernetes_network_policy" "allow_prometheus_scrape_demo" {
  metadata {
    name      = "allow-prometheus-scrape"
    namespace = var.demo_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = var.observability_namespace
          }
        }
      }
      # Portas de métricas dos serviços do OTel Demo e do Linkerd proxy
      ports {
        port     = "8080"
        protocol = "TCP"
      }
      ports {
        port     = "9090"
        protocol = "TCP"
      }
      ports {
        port     = "9464"
        protocol = "TCP"
      }
      ports {
        port     = "4191"
        protocol = "TCP"
      }
    }
  }
}

# --- Allow: Linkerd control plane → todos os namespaces ---

resource "kubernetes_network_policy" "allow_linkerd_to_observability" {
  metadata {
    name      = "allow-linkerd-control-plane"
    namespace = var.observability_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "linkerd"
          }
        }
      }
    }
  }
}

resource "kubernetes_network_policy" "allow_linkerd_to_demo" {
  metadata {
    name      = "allow-linkerd-control-plane"
    namespace = var.demo_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "linkerd"
          }
        }
      }
    }
  }
}

# --- Allow: Ingress NGINX → observability (Grafana, Prometheus, AlertManager) ---

resource "kubernetes_network_policy" "allow_ingress_to_observability" {
  metadata {
    name      = "allow-ingress-nginx"
    namespace = var.observability_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "ingress-nginx"
          }
        }
      }
      ports {
        port     = "80"
        protocol = "TCP"
      }
      ports {
        port     = "9090"
        protocol = "TCP"
      }
      ports {
        port     = "9093"
        protocol = "TCP"
      }
      ports {
        port     = "3000"
        protocol = "TCP"
      }
    }
  }
}

# --- Allow: Ingress NGINX → demo (Frontend Proxy) ---

resource "kubernetes_network_policy" "allow_ingress_to_demo" {
  metadata {
    name      = "allow-ingress-nginx"
    namespace = var.demo_namespace
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      from {
        namespace_selector {
          match_labels = {
            "kubernetes.io/metadata.name" = "ingress-nginx"
          }
        }
      }
      ports {
        port     = "8080"
        protocol = "TCP"
      }
    }
  }
}
