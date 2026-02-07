# Certificados TLS para o Linkerd (mTLS entre serviços)

resource "tls_private_key" "trust_anchor" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_self_signed_cert" "trust_anchor" {
  private_key_pem = tls_private_key.trust_anchor.private_key_pem

  subject {
    common_name = "root.linkerd.cluster.local"
  }

  validity_period_hours = var.trust_anchor_validity_hours
  is_ca_certificate     = true

  allowed_uses = [
    "cert_signing",
    "crl_signing",
  ]
}

resource "tls_private_key" "issuer" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

resource "tls_cert_request" "issuer" {
  private_key_pem = tls_private_key.issuer.private_key_pem

  subject {
    common_name = "identity.linkerd.cluster.local"
  }
}

resource "tls_locally_signed_cert" "issuer" {
  cert_request_pem      = tls_cert_request.issuer.cert_request_pem
  ca_private_key_pem    = tls_private_key.trust_anchor.private_key_pem
  ca_cert_pem           = tls_self_signed_cert.trust_anchor.cert_pem
  validity_period_hours = var.issuer_validity_hours
  is_ca_certificate     = true

  allowed_uses = [
    "cert_signing",
    "crl_signing",
  ]
}

# Namespace do Linkerd com labels obrigatórias
resource "kubernetes_namespace" "linkerd" {
  metadata {
    name = "linkerd"
    labels = {
      "linkerd.io/is-control-plane"          = "true"
      "config.linkerd.io/admission-webhooks" = "disabled"
      "linkerd.io/control-plane-ns"          = "linkerd"
    }
    annotations = {
      "linkerd.io/inject" = "disabled"
    }
  }
}

# CRDs do Linkerd (devem ser instalados antes do control plane)
resource "helm_release" "linkerd_crds" {
  name       = "linkerd-crds"
  repository = "https://helm.linkerd.io/edge"
  chart      = "linkerd-crds"

  namespace = kubernetes_namespace.linkerd.metadata[0].name
  timeout   = 300
}

# Control Plane do Linkerd
resource "helm_release" "linkerd_control_plane" {
  name       = "linkerd-control-plane"
  repository = "https://helm.linkerd.io/edge"
  chart      = "linkerd-control-plane"

  namespace = kubernetes_namespace.linkerd.metadata[0].name
  timeout   = 600

  depends_on = [helm_release.linkerd_crds]

  set {
    name  = "identityTrustAnchorsPEM"
    value = tls_self_signed_cert.trust_anchor.cert_pem
  }

  set {
    name  = "identity.issuer.tls.crtPEM"
    value = tls_locally_signed_cert.issuer.cert_pem
  }

  set {
    name  = "identity.issuer.tls.keyPEM"
    value = tls_private_key.issuer.private_key_pem
  }

  values = [yamlencode({
    # Necessário para Kind (iptables como root)
    proxyInit = {
      runAsRoot = true
    }

    proxy = {
      resources = {
        cpu = {
          request = "10m"
        }
        memory = {
          request = "20Mi"
          limit   = "250Mi"
        }
      }
    }

    # Desabilitar heartbeat — falha em Kind (sem internet e sem linkerd-viz)
    disableHeartBeat = true
  })]
}
