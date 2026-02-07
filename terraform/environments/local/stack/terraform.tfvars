# Stack — Configurações para o ambiente local
#
# Senhas podem ser sobrescritas via:
#   terraform apply -var="grafana_admin_password=MyPassword123"
#   ou via TF_VAR_grafana_admin_password=MyPassword123
#
# Os defaults em variables.tf são suficientes para uso local.
# Em produção, NUNCA use defaults — exija input ou use secrets manager.

grafana_admin_password = "Obs3rvability!Lab"
minio_root_password    = "Min10!Obs3rvLab"
