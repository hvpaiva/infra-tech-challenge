output "namespace" {
  description = "Namespace onde a stack de observabilidade está instalada"
  value       = kubernetes_namespace.observability.metadata[0].name
}

output "grafana_service" {
  description = "DNS interno do Grafana"
  value       = "kube-prometheus-stack-grafana.observability.svc.cluster.local"
}

output "prometheus_service" {
  description = "DNS interno do Prometheus"
  value       = "kube-prometheus-stack-prometheus.observability.svc.cluster.local"
}

output "loki_service" {
  description = "DNS interno do Loki gateway"
  value       = "loki-gateway.observability.svc.cluster.local"
}

output "tempo_service" {
  description = "DNS interno do Tempo"
  value       = "tempo.observability.svc.cluster.local"
}
