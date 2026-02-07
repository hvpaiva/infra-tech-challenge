variable "trust_anchor_validity_hours" {
  description = "Validade do certificado trust anchor em horas (padrão: 10 anos)"
  type        = number
  default     = 87600
}

variable "issuer_validity_hours" {
  description = "Validade do certificado issuer em horas (padrão: 1 ano)"
  type        = number
  default     = 8760
}
