output "namespace" {
  description = "Namespace onde a aplicação demo está instalada"
  value       = kubernetes_namespace.demo.metadata[0].name
}

output "frontend_service" {
  description = "DNS interno do frontend-proxy"
  value       = "frontend-proxy.demo.svc.cluster.local"
}
