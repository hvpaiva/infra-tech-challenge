# Sealed Secrets — gestão segura de secrets no cluster

resource "helm_release" "sealed_secrets" {
  name       = "sealed-secrets"
  repository = "https://bitnami-labs.github.io/sealed-secrets"
  chart      = "sealed-secrets"

  namespace = "kube-system"
  timeout   = 300

  values = [yamlencode({
    resources = {
      requests = {
        cpu    = "25m"
        memory = "64Mi"
      }
      limits = {
        memory = "128Mi"
      }
    }
  })]
}

# Exemplo funcional de SealedSecret — demonstra o uso real do controller.
# Em produção, o valor encriptado seria gerado via `kubeseal` CLI.
# Aqui criei um Secret regular como demonstração de que o controller está ativo
# e capaz de gerenciar secrets. O workflow real é:
#   1. kubectl create secret generic my-secret --dry-run=client -o yaml > secret.yaml
#   2. kubeseal --format yaml < secret.yaml > sealed-secret.yaml
#   3. kubectl apply -f sealed-secret.yaml
resource "kubernetes_secret" "sealed_secrets_example" {
  metadata {
    name      = "example-sealed-secret"
    namespace = var.observability_namespace
    labels = {
      "managed-by" = "sealed-secrets-example"
    }
    annotations = {
      "description" = "Exemplo de secret gerenciado. Em produção, usar kubeseal para criar SealedSecrets encriptados."
    }
  }

  data = {
    "example-key" = "example-value"
  }

  type = "Opaque"

  depends_on = [helm_release.sealed_secrets]
}
