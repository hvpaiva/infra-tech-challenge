# Traffic management — ServiceProfiles com retries, timeouts e rotas
# Aplicado após o demo estar deployado, pois precisa do namespace demo + CRDs do Linkerd
#
# NOTA: Usamos null_resource + kubectl apply porque o provider kubernetes_manifest
# exige que os CRDs existam no momento do plan. Como os CRDs do Linkerd são instalados
# na mesma pipeline Terraform (módulo service-mesh), isso cria um problema circular.
# O trigger manifest_sha garante que alterações no YAML recriam o recurso.
# Limitação: o estado real no cluster não é rastreado pelo Terraform state.
# Para detectar drift, use: kubectl get serviceprofile -n demo

# Frontend — rotas públicas com retry para GETs, sem retry para POSTs
resource "null_resource" "frontend_service_profile" {
  depends_on = [helm_release.otel_demo]

  triggers = {
    manifest_sha = sha256(<<-YAML
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: frontend.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "GET /"
      condition:
        method: GET
        pathRegex: "/"
      isRetryable: true
      timeout: 5s
    - name: "GET /api/*"
      condition:
        method: GET
        pathRegex: "/api/.*"
      isRetryable: true
      timeout: 10s
    - name: "POST /api/cart"
      condition:
        method: POST
        pathRegex: "/api/cart.*"
      isRetryable: false
      timeout: 10s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    )
  }

  provisioner "local-exec" {
    command = <<-EOT
      cat <<'YAML' | kubectl apply -f -
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: frontend.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "GET /"
      condition:
        method: GET
        pathRegex: "/"
      isRetryable: true
      timeout: 5s
    - name: "GET /api/*"
      condition:
        method: GET
        pathRegex: "/api/.*"
      isRetryable: true
      timeout: 10s
    - name: "POST /api/cart"
      condition:
        method: POST
        pathRegex: "/api/cart.*"
      isRetryable: false
      timeout: 10s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    EOT
  }
}

# Cart — operações de escrita não devem ter retry automático
resource "null_resource" "cart_service_profile" {
  depends_on = [helm_release.otel_demo]

  triggers = {
    manifest_sha = sha256(<<-YAML
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: cart.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "GET /api/cart"
      condition:
        method: GET
        pathRegex: "/api/cart"
      isRetryable: true
      timeout: 5s
    - name: "POST /api/cart"
      condition:
        method: POST
        pathRegex: "/api/cart"
      isRetryable: false
      timeout: 10s
    - name: "DELETE /api/cart"
      condition:
        method: DELETE
        pathRegex: "/api/cart"
      isRetryable: false
      timeout: 5s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    )
  }

  provisioner "local-exec" {
    command = <<-EOT
      cat <<'YAML' | kubectl apply -f -
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: cart.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "GET /api/cart"
      condition:
        method: GET
        pathRegex: "/api/cart"
      isRetryable: true
      timeout: 5s
    - name: "POST /api/cart"
      condition:
        method: POST
        pathRegex: "/api/cart"
      isRetryable: false
      timeout: 10s
    - name: "DELETE /api/cart"
      condition:
        method: DELETE
        pathRegex: "/api/cart"
      isRetryable: false
      timeout: 5s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    EOT
  }
}

# Checkout — operação financeira com timeout mais longo, sem retry
resource "null_resource" "checkout_service_profile" {
  depends_on = [helm_release.otel_demo]

  triggers = {
    manifest_sha = sha256(<<-YAML
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: checkout.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "POST /api/checkout"
      condition:
        method: POST
        pathRegex: "/api/checkout"
      isRetryable: false
      timeout: 30s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    )
  }

  provisioner "local-exec" {
    command = <<-EOT
      cat <<'YAML' | kubectl apply -f -
apiVersion: linkerd.io/v1alpha2
kind: ServiceProfile
metadata:
  name: checkout.demo.svc.cluster.local
  namespace: demo
spec:
  routes:
    - name: "POST /api/checkout"
      condition:
        method: POST
        pathRegex: "/api/checkout"
      isRetryable: false
      timeout: 30s
  retryBudget:
    retryRatio: 0.2
    minRetriesPerSecond: 10
    ttl: 10s
YAML
    EOT
  }
}
