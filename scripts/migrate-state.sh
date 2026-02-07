#!/usr/bin/env bash
set -euo pipefail

# Observability Lab — Migrate Terraform State to MinIO
#
# Migra o state local para o backend S3 (MinIO) rodando no cluster.
#
# Problema chicken-and-egg:
#   MinIO roda dentro do cluster, mas o cluster é criado pelo Terraform.
#   O primeiro deploy usa state local, depois migra para o MinIO.

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

TF_CLUSTER_DIR="terraform/environments/local/cluster"
TF_STACK_DIR="terraform/environments/local/stack"
CLUSTER_BACKEND="${TF_CLUSTER_DIR}/backend.tf"
STACK_BACKEND="${TF_STACK_DIR}/backend.tf"
CLUSTER_HCL="${TF_CLUSTER_DIR}/backend.s3.hcl"
STACK_HCL="${TF_STACK_DIR}/backend.s3.hcl"

BACKEND_BLOCK='
terraform {
  backend "s3" {}
}
'

echo "============================================"
echo "  Terraform State Migration → MinIO"
echo "============================================"
echo ""

# 1. Check cluster is running
if ! kubectl cluster-info &>/dev/null; then
    printf "${RED}ERROR: Cluster is not running. Deploy first with: make deploy${NC}\n"
    exit 1
fi

# 2. Check MinIO is running
if ! kubectl get pods -n minio --no-headers 2>/dev/null | grep -q 'Running'; then
    printf "${RED}ERROR: MinIO is not running. Deploy first with: make deploy${NC}\n"
    exit 1
fi

# 3. Verify backend.s3.hcl files exist
for HCL in "$CLUSTER_HCL" "$STACK_HCL"; do
    if [[ ! -f "$HCL" ]]; then
        printf "${RED}ERROR: Missing backend config: ${HCL}${NC}\n"
        exit 1
    fi
done

# 4. Start port-forward in background
printf "${BOLD}[1/5]${NC} Starting MinIO port-forward...\n"
kubectl port-forward -n minio svc/minio 9000:9000 &>/dev/null &
PF_PID=$!
sleep 2

# Verify port-forward is working
if ! kill -0 "$PF_PID" 2>/dev/null; then
    printf "${RED}ERROR: Port-forward failed. Is port 9000 already in use?${NC}\n"
    exit 1
fi
printf "  ${GREEN}Port-forward active (PID: ${PF_PID})${NC}\n"

# Cleanup on exit
cleanup() {
    kill "$PF_PID" 2>/dev/null || true
}
trap cleanup EXIT

# 5. Add backend block to backend.tf files (partial backend config)
printf "${BOLD}[2/5]${NC} Activating S3 backend in both stages...\n"

for BACKEND_FILE in "$CLUSTER_BACKEND" "$STACK_BACKEND"; do
    if grep -q 'backend "s3"' "$BACKEND_FILE" 2>/dev/null; then
        printf "  ${YELLOW}Backend block already present: ${BACKEND_FILE}${NC}\n"
    else
        echo "$BACKEND_BLOCK" >> "$BACKEND_FILE"
        printf "  ${GREEN}Backend block added: ${BACKEND_FILE}${NC}\n"
    fi
done

# 6. Migrate cluster state
printf "${BOLD}[3/5]${NC} Migrating cluster stage state...\n"
echo ""
terraform -chdir="$TF_CLUSTER_DIR" init -backend-config=backend.s3.hcl -migrate-state

# 7. Migrate stack state
printf "\n${BOLD}[4/5]${NC} Migrating stack stage state...\n"
echo ""
terraform -chdir="$TF_STACK_DIR" init -backend-config=backend.s3.hcl -migrate-state

# 8. Verify
printf "\n${BOLD}[5/5]${NC} Verifying remote state...\n"

terraform -chdir="$TF_CLUSTER_DIR" state list >/dev/null 2>&1 && \
    printf "  ${GREEN}Cluster state successfully migrated!${NC}\n" || \
    printf "  ${RED}Cluster state verification failed.${NC}\n"

terraform -chdir="$TF_STACK_DIR" state list >/dev/null 2>&1 && \
    printf "  ${GREEN}Stack state successfully migrated!${NC}\n" || \
    printf "  ${RED}Stack state verification failed.${NC}\n"

echo ""
echo "============================================"
printf "  ${GREEN}Migration complete.${NC}\n"
echo ""
echo "  State is now stored in MinIO at:"
echo "    s3://terraform-state/observability-lab/cluster/terraform.tfstate"
echo "    s3://terraform-state/observability-lab/stack/terraform.tfstate"
echo ""
echo "  To access MinIO, keep a port-forward running:"
echo "    kubectl port-forward -n minio svc/minio 9000:9000"
echo ""
echo "  To revert to local state:"
echo "    Remove the 'terraform { backend \"s3\" {} }' block from backend.tf"
echo "    Run: terraform init -migrate-state"
echo "============================================"
