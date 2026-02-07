# Remote State — MinIO S3 Backend
#
# O state inicia localmente. Após o deploy, migre para MinIO:
#   ./scripts/migrate-state.sh
#
# O script adiciona o bloco backend "s3" neste arquivo e executa
# terraform init com a configuração parcial de backend.s3.hcl.
#
# Para reverter ao state local, remova o bloco abaixo e execute:
#   terraform init -migrate-state
