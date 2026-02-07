output "namespace" {
  description = "Namespace do control plane do Linkerd"
  value       = kubernetes_namespace.linkerd.metadata[0].name
}
