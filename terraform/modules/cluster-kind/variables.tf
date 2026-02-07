variable "cluster_name" {
  description = "Nome do cluster a ser criado"
  type        = string
}

variable "calico_version" {
  description = "Versão do Calico CNI"
  type        = string
  default     = "3.27.0"
}

variable "ingress_nginx_version" {
  description = "Versão do NGINX Ingress Controller (manifesto Kind)"
  type        = string
  default     = "1.11.3"
}
