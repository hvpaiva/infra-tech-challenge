#!/usr/bin/env bash
set -euo pipefail

# Preflight check — verifies prerequisites before deploying the Observability Lab.

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS=0
FAIL=0
WARN=0

pass() { PASS=$((PASS + 1)); printf "${GREEN}[PASS]${NC} %s\n" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf "${RED}[FAIL]${NC} %s\n" "$1"; }
warn() { WARN=$((WARN + 1)); printf "${YELLOW}[WARN]${NC} %s\n" "$1"; }

echo "============================================"
echo "  Observability Lab — Preflight Check"
echo "============================================"
echo ""

# --- Required tools ---

echo "--- Required Tools ---"

# Terraform >= 1.5
if command -v terraform &>/dev/null; then
    TF_VERSION=$(terraform version -json 2>/dev/null | grep -oP '"terraform_version":\s*"\K[^"]+' || terraform version | head -1 | grep -oP 'v?\K[0-9]+\.[0-9]+\.[0-9]+')
    TF_MAJOR=$(echo "$TF_VERSION" | cut -d. -f1)
    TF_MINOR=$(echo "$TF_VERSION" | cut -d. -f2)
    if [[ "$TF_MAJOR" -gt 1 ]] || { [[ "$TF_MAJOR" -eq 1 ]] && [[ "$TF_MINOR" -ge 5 ]]; }; then
        pass "terraform v${TF_VERSION} (>= 1.5)"
    else
        fail "terraform v${TF_VERSION} found but >= 1.5 required"
    fi
else
    fail "terraform not found (>= 1.5 required)"
fi

# Kind
if command -v kind &>/dev/null; then
    KIND_VERSION=$(kind version 2>/dev/null | grep -oP 'v?\K[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "unknown")
    pass "kind v${KIND_VERSION}"
else
    fail "kind not found — install from https://kind.sigs.k8s.io/"
fi

# Docker + daemon
if command -v docker &>/dev/null; then
    if docker info &>/dev/null; then
        pass "docker is installed and daemon is running"
    else
        fail "docker is installed but daemon is not running"
    fi
else
    fail "docker not found — install from https://docs.docker.com/get-docker/"
fi

# kubectl
if command -v kubectl &>/dev/null; then
    KUBECTL_VERSION=$(kubectl version --client -o json 2>/dev/null | grep -oP '"gitVersion":\s*"\K[^"]+' || echo "unknown")
    pass "kubectl ${KUBECTL_VERSION}"
else
    fail "kubectl not found — install from https://kubernetes.io/docs/tasks/tools/"
fi

echo ""

# --- Optional tools ---

echo "--- Optional Tools ---"

# tflint
if command -v tflint &>/dev/null; then
    TFLINT_VERSION=$(tflint --version 2>/dev/null | grep -oP 'v?\K[0-9]+\.[0-9]+\.[0-9]+' || echo "unknown")
    pass "tflint v${TFLINT_VERSION}"
else
    warn "tflint not found — recommended for linting (make lint)"
fi

# pre-commit
if command -v pre-commit &>/dev/null; then
    PRECOMMIT_VERSION=$(pre-commit --version 2>/dev/null | grep -oP '[0-9]+\.[0-9]+\.[0-9]+' || echo "unknown")
    pass "pre-commit v${PRECOMMIT_VERSION}"
else
    warn "pre-commit not found — recommended for git hooks"
fi

# helm (optional, useful for debugging)
if command -v helm &>/dev/null; then
    HELM_VERSION=$(helm version --short 2>/dev/null | grep -oP 'v?\K[0-9]+\.[0-9]+\.[0-9]+' || echo "unknown")
    pass "helm v${HELM_VERSION}"
else
    warn "helm not found — optional, useful for debugging chart values"
fi

echo ""

# --- System resources ---

echo "--- System Resources ---"

# Check available disk space (need at least 10GB for images)
AVAIL_GB=$(df -BG . 2>/dev/null | tail -1 | awk '{print $4}' | tr -d 'G')
if [[ -n "$AVAIL_GB" ]] && [[ "$AVAIL_GB" -ge 10 ]]; then
    pass "Disk space: ${AVAIL_GB}GB available (>= 10GB recommended)"
else
    warn "Disk space: ${AVAIL_GB:-unknown}GB available (10GB+ recommended for Docker images)"
fi

# Check Docker disk usage
if command -v docker &>/dev/null && docker info &>/dev/null; then
    DOCKER_ROOT=$(docker info 2>/dev/null | grep "Docker Root Dir" | awk '{print $NF}')
    if [[ -n "$DOCKER_ROOT" ]]; then
        DOCKER_AVAIL=$(df -BG "$DOCKER_ROOT" 2>/dev/null | tail -1 | awk '{print $4}' | tr -d 'G')
        if [[ -n "$DOCKER_AVAIL" ]] && [[ "$DOCKER_AVAIL" -ge 10 ]]; then
            pass "Docker storage: ${DOCKER_AVAIL}GB available"
        else
            warn "Docker storage: ${DOCKER_AVAIL:-unknown}GB available (10GB+ recommended)"
        fi
    fi
fi

echo ""

# --- Summary ---

echo "============================================"
TOTAL=$((PASS + FAIL + WARN))
printf "  Results: ${GREEN}%d passed${NC}, ${RED}%d failed${NC}, ${YELLOW}%d warnings${NC}\n" "$PASS" "$FAIL" "$WARN"
echo "============================================"

if [[ "$FAIL" -gt 0 ]]; then
    echo ""
    printf "${RED}Fix the above failures before deploying.${NC}\n"
    exit 1
fi

echo ""
printf "${GREEN}All prerequisites met. Ready to deploy!${NC}\n"
exit 0
