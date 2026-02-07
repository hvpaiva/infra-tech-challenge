#!/usr/bin/env bash
set -euo pipefail

# Observability Lab — Environment Setup
#
# Installs all required prerequisites on a clean machine.
# Supports Linux (apt/dnf/pacman) and macOS (brew).

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BOLD='\033[1m'
NC='\033[0m'

info()  { printf "${BOLD}[INFO]${NC}  %s\n" "$1"; }
ok()    { printf "${GREEN}[OK]${NC}    %s\n" "$1"; }
warn()  { printf "${YELLOW}[WARN]${NC}  %s\n" "$1"; }
error() { printf "${RED}[ERROR]${NC} %s\n" "$1"; }

OS="$(uname -s)"
ARCH="$(uname -m)"

echo "============================================"
echo "  Observability Lab — Setup"
echo "============================================"
echo "  OS:   ${OS}"
echo "  Arch: ${ARCH}"
echo "============================================"
echo ""

# --- Docker ---
section_docker() {
    info "Checking Docker..."
    if command -v docker &>/dev/null; then
        if docker info &>/dev/null; then
            ok "Docker is installed and running"
        else
            warn "Docker is installed but the daemon is not running."
            echo "  Start Docker Desktop or run: sudo systemctl start docker"
        fi
    else
        error "Docker is not installed."
        echo ""
        echo "  Install Docker:"
        case "$OS" in
            Linux)  echo "    https://docs.docker.com/engine/install/" ;;
            Darwin) echo "    https://docs.docker.com/desktop/install/mac-install/" ;;
        esac
        echo ""
        echo "  Docker must be installed manually before continuing."
        exit 1
    fi
}

# --- Terraform ---
section_terraform() {
    info "Checking Terraform..."
    if command -v terraform &>/dev/null; then
        TF_VERSION=$(terraform version -json 2>/dev/null | grep -oP '"terraform_version":\s*"\K[^"]+' || terraform version | head -1 | grep -oP 'v?\K[0-9]+\.[0-9]+\.[0-9]+')
        ok "Terraform v${TF_VERSION} already installed"
    else
        info "Installing Terraform..."
        case "$OS" in
            Darwin)
                if command -v brew &>/dev/null; then
                    brew tap hashicorp/tap && brew install hashicorp/tap/terraform
                else
                    error "Homebrew not found. Install from https://brew.sh/ first."
                    exit 1
                fi
                ;;
            Linux)
                if command -v apt-get &>/dev/null; then
                    sudo apt-get update -qq
                    sudo apt-get install -y -qq gnupg software-properties-common
                    wget -qO- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
                    echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
                    sudo apt-get update -qq && sudo apt-get install -y -qq terraform
                elif command -v dnf &>/dev/null; then
                    sudo dnf install -y dnf-plugins-core
                    sudo dnf config-manager --add-repo https://rpm.releases.hashicorp.com/fedora/hashicorp.repo
                    sudo dnf install -y terraform
                elif command -v pacman &>/dev/null; then
                    sudo pacman -S --noconfirm terraform
                else
                    error "Unsupported package manager. Install Terraform manually: https://developer.hashicorp.com/terraform/install"
                    exit 1
                fi
                ;;
        esac
        ok "Terraform installed: $(terraform version | head -1)"
    fi
}

# --- Kind ---
section_kind() {
    info "Checking Kind..."
    if command -v kind &>/dev/null; then
        ok "Kind $(kind version) already installed"
    else
        info "Installing Kind..."
        case "$OS" in
            Darwin)
                brew install kind
                ;;
            Linux)
                local kind_arch="amd64"
                [[ "$ARCH" == "aarch64" ]] && kind_arch="arm64"
                curl -Lo ./kind "https://kind.sigs.k8s.io/dl/v0.24.0/kind-linux-${kind_arch}"
                chmod +x ./kind
                sudo mv ./kind /usr/local/bin/kind
                ;;
        esac
        ok "Kind installed: $(kind version)"
    fi
}

# --- kubectl ---
section_kubectl() {
    info "Checking kubectl..."
    if command -v kubectl &>/dev/null; then
        ok "kubectl already installed"
    else
        info "Installing kubectl..."
        case "$OS" in
            Darwin)
                brew install kubectl
                ;;
            Linux)
                local kube_arch="amd64"
                [[ "$ARCH" == "aarch64" ]] && kube_arch="arm64"
                local kube_version
                kube_version=$(curl -sL https://dl.k8s.io/release/stable.txt)
                curl -LO "https://dl.k8s.io/release/${kube_version}/bin/linux/${kube_arch}/kubectl"
                chmod +x kubectl
                sudo mv kubectl /usr/local/bin/kubectl
                ;;
        esac
        ok "kubectl installed: $(kubectl version --client --short 2>/dev/null || kubectl version --client)"
    fi
}

# Run all checks
section_docker
echo ""
section_terraform
echo ""
section_kind
echo ""
section_kubectl

echo ""
echo "============================================"
printf "  ${GREEN}Setup complete!${NC}\n"
echo ""
echo "  Next steps:"
echo "    make deploy    # Deploy the full stack"
echo "    make test      # Validate infrastructure"
echo "============================================"
