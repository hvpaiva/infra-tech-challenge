output "observability_admin_sa" {
  description = "ServiceAccount do admin de observabilidade"
  value       = kubernetes_service_account.observability_admin.metadata[0].name
}

output "demo_admin_sa" {
  description = "ServiceAccount do admin da aplicação demo"
  value       = kubernetes_service_account.demo_admin.metadata[0].name
}
