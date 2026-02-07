output "namespace" {
  description = "Namespace onde o MinIO está instalado"
  value       = kubernetes_namespace.minio.metadata[0].name
}

output "endpoint" {
  description = "Endpoint interno do MinIO"
  value       = "minio.minio.svc.cluster.local:9000"
}
