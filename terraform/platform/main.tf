locals {
  apps       = "${path.root}/../../apps"
  components = "${local.apps}/components"

  cloud_provider = var.env == "prod" ? nonsensitive(data.doppler_secrets.this.map.CLOUD_PROVIDER) : "proxmox"
  cloud_region   = var.env == "prod" ? nonsensitive(data.doppler_secrets.this.map.CLOUD_REGION) : ""

  cloud_storage = var.env == "prod" ? {
    bucket   = nonsensitive(data.doppler_secrets.this.map.OBJECT_STORAGE_BUCKET)
    endpoint = nonsensitive(data.doppler_secrets.this.map.OBJECT_STORAGE_ENDPOINT)
    host     = trimprefix(nonsensitive(data.doppler_secrets.this.map.OBJECT_STORAGE_ENDPOINT), "https://")
    region   = nonsensitive(data.doppler_secrets.this.map.OBJECT_STORAGE_REGION)
  } : {}

  host_suffix = var.env == "prod" ? "" : "-${var.env}"
  argocd_host = "argocd${local.host_suffix}.${var.public_domain}"
  auth_host   = "auth${local.host_suffix}.${var.public_domain}"

  secrets    = data.doppler_secrets.this.map
  kubeconfig = yamldecode(local.secrets.KUBECONFIG)
  kube = {
    host                   = local.kubeconfig.clusters[0].cluster.server
    cluster_ca_certificate = base64decode(local.kubeconfig.clusters[0].cluster["certificate-authority-data"])
    client_certificate     = base64decode(local.kubeconfig.users[0].user["client-certificate-data"])
    client_key             = base64decode(local.kubeconfig.users[0].user["client-key-data"])
  }

  chart_versions = {
    for name, dir in local.chart_directories : name => yamldecode(file("${dir}/Chart.yaml")).version
  }

  chart_directories = {
    "gateway-api"        = "${local.components}/gateway-api"
    "cluster-autoscaler" = "${local.components}/cluster-autoscaler"
    "talos-ccm"          = "${local.components}/talos-ccm"
    cilium               = "${local.components}/cilium"
    "argo-cd"            = "${local.components}/argo-cd"
    "argocd-bootstrap"   = "${local.apps}/argocd/bootstrap"
  }

  chart_values = {
    for name, dir in local.chart_directories : name => concat(
      [for f in ["${dir}/values.yaml", "${dir}/environments/${var.env}/values.yaml"] : file(f) if fileexists(f)],
      name == "argo-cd" ? [local.argocd_public_values] : [],
    )
  }

  argocd_public_values = yamlencode({
    "argo-cd" = {
      configs = {
        cm = {
          url           = "https://${local.argocd_host}"
          "oidc.config" = <<-EOT
            name: Dex
            issuer: https://${local.auth_host}/dex
            clientID: argocd
            clientSecret: $argocd-oidc:client-secret
            requestedScopes: [openid, profile, email]
            enablePKCEAuthentication: true
          EOT
        }
      }
    }
  })
}

data "doppler_secrets" "this" {
  project = "talos-proxmox"
  config  = var.env
}
