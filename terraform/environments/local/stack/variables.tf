variable "grafana_admin_password" {
  description = "Senha do admin do Grafana (mínimo 12 caracteres)"
  type        = string
  sensitive   = true
  default     = "Obs3rvability!Lab"

  validation {
    condition     = length(var.grafana_admin_password) >= 12
    error_message = "A senha do Grafana deve ter pelo menos 12 caracteres."
  }
}

variable "minio_root_password" {
  description = "Senha root do MinIO (mínimo 12 caracteres)"
  type        = string
  sensitive   = true
  default     = "Min10!Obs3rvLab"

  validation {
    condition     = length(var.minio_root_password) >= 12
    error_message = "A senha do MinIO deve ter pelo menos 12 caracteres."
  }
}
