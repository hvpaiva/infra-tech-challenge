variable "bucket_name" {
  description = "Nome do bucket S3 para armazenar o state do Terraform"
  type        = string
  default     = "terraform-state"
}

variable "minio_root_user" {
  description = "Usuário root do MinIO"
  type        = string
  default     = "minioadmin"
}

variable "minio_root_password" {
  description = "Senha root do MinIO"
  type        = string
  sensitive   = true
  default     = "minioadmin"
}
