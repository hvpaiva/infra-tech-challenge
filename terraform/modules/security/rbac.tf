# RBAC — Controle de acesso baseado em papéis

# --- Observability Namespace ---

resource "kubernetes_service_account" "observability_admin" {
  metadata {
    name      = "observability-admin"
    namespace = var.observability_namespace
  }
}

resource "kubernetes_service_account" "observability_viewer" {
  metadata {
    name      = "observability-viewer"
    namespace = var.observability_namespace
  }
}

resource "kubernetes_cluster_role" "observability_admin" {
  metadata {
    name = "observability-admin"
  }

  rule {
    api_groups = ["", "apps", "monitoring.coreos.com"]
    resources  = ["*"]
    verbs      = ["*"]
  }
}

resource "kubernetes_cluster_role" "observability_viewer" {
  metadata {
    name = "observability-viewer"
  }

  rule {
    api_groups = ["", "apps"]
    resources  = ["pods", "services", "configmaps", "deployments", "statefulsets"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = ["monitoring.coreos.com"]
    resources  = ["prometheuses", "alertmanagers", "servicemonitors", "prometheusrules"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_cluster_role_binding" "observability_admin" {
  metadata {
    name = "observability-admin-binding"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.observability_admin.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.observability_admin.metadata[0].name
    namespace = var.observability_namespace
  }
}

resource "kubernetes_cluster_role_binding" "observability_viewer" {
  metadata {
    name = "observability-viewer-binding"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role.observability_viewer.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.observability_viewer.metadata[0].name
    namespace = var.observability_namespace
  }
}

# --- Demo Namespace ---

resource "kubernetes_service_account" "demo_admin" {
  metadata {
    name      = "demo-admin"
    namespace = var.demo_namespace
  }
}

resource "kubernetes_service_account" "demo_viewer" {
  metadata {
    name      = "demo-viewer"
    namespace = var.demo_namespace
  }
}

resource "kubernetes_role" "demo_admin" {
  metadata {
    name      = "demo-admin"
    namespace = var.demo_namespace
  }

  rule {
    api_groups = ["", "apps", "batch"]
    resources  = ["*"]
    verbs      = ["*"]
  }
}

resource "kubernetes_role" "demo_viewer" {
  metadata {
    name      = "demo-viewer"
    namespace = var.demo_namespace
  }

  rule {
    api_groups = ["", "apps"]
    resources  = ["pods", "services", "deployments", "configmaps"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding" "demo_admin" {
  metadata {
    name      = "demo-admin-binding"
    namespace = var.demo_namespace
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.demo_admin.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.demo_admin.metadata[0].name
    namespace = var.demo_namespace
  }
}

resource "kubernetes_role_binding" "demo_viewer" {
  metadata {
    name      = "demo-viewer-binding"
    namespace = var.demo_namespace
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role.demo_viewer.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account.demo_viewer.metadata[0].name
    namespace = var.demo_namespace
  }
}
