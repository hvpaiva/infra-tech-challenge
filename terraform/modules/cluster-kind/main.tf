resource "null_resource" "kind_cluster" {

  triggers = {
    cluster_name = var.cluster_name
  }

  provisioner "local-exec" {
    command = <<EOT
      if ! kind get clusters | grep -q ${self.triggers.cluster_name}; then
        kind create cluster --name ${self.triggers.cluster_name} --config ${path.module}/kind-config.yaml
      fi
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "kind delete cluster --name ${self.triggers.cluster_name}"
  }
}

# Instalar Calico como CNI (necessário para enforcement de NetworkPolicies)
resource "null_resource" "calico" {
  depends_on = [null_resource.kind_cluster]

  triggers = {
    cluster_name = var.cluster_name
  }

  provisioner "local-exec" {
    command = <<EOT
      kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v${var.calico_version}/manifests/calico.yaml
      echo "Aguardando Calico ficar pronto..."
      kubectl wait --for=condition=Available deployment/calico-kube-controllers -n kube-system --timeout=120s
      kubectl wait --for=condition=Ready pods -l k8s-app=calico-node -n kube-system --timeout=120s
    EOT
  }
}

# Instalar NGINX Ingress Controller (manifesto otimizado para Kind)
resource "null_resource" "ingress_nginx" {
  depends_on = [null_resource.calico]

  triggers = {
    cluster_name = var.cluster_name
  }

  provisioner "local-exec" {
    command = <<EOT
      kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v${var.ingress_nginx_version}/deploy/static/provider/kind/deploy.yaml
      echo "Aguardando Ingress NGINX ficar pronto..."
      kubectl wait --namespace ingress-nginx \
        --for=condition=Ready pod \
        --selector=app.kubernetes.io/component=controller \
        --timeout=120s
    EOT
  }
}
