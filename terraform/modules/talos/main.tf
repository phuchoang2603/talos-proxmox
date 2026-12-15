resource "talos_machine_secrets" "this" {}

locals {
  controlplane_patches = [
    yamlencode({
      apiVersion    = "v1alpha1"
      kind          = "KubeAuditPolicyConfig"
      configuration = yamldecode(file("${path.module}/audit-policy.yaml"))
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeAPIServerConfig"
      extraArgs = {
        "runtime-config"           = "certificates.k8s.io/v1beta1=true"
        "service-account-jwks-uri" = "${var.service_account_issuer}/openid/v1/jwks"
      }
      env = { GOMEMLIMIT = "6GiB" }
      resources = {
        requests = { cpu = "500m", memory = "7Gi" }
        limits   = { memory = "7Gi" }
      }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeServiceAccountConfig"
      issuer     = { issuerURL = var.service_account_issuer }
    }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeAuthenticationConfig"
      configuration = {
        anonymous = {
          enabled    = true
          conditions = [for path in ["/livez", "/readyz", "/healthz", "/.well-known/openid-configuration", "/openid/v1/jwks"] : { path = path }]
        }
        jwt = []
      }
    }),
    yamlencode(merge({
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      labels = {
        "node.kubernetes.io/exclude-from-external-load-balancers" = { "$patch" = "delete" }
      }
      }, var.controlplane_schedulable ? {
      taints = { "node-role.kubernetes.io/control-plane" = { "$patch" = "delete" } }
    } : {})),
    yamlencode({ apiVersion = "v1alpha1", kind = "KubeProxyConfig", enabled = false }),
    yamlencode({ apiVersion = "v1alpha1", kind = "KubeFlannelCNIConfig", "$patch" = "delete" }),
  ]
  common_patches = [
    yamlencode({ apiVersion = "v1alpha1", kind = "SysctlConfig", params = { "user.max_user_namespaces" = "1024" } }),
    yamlencode({ apiVersion = "v1alpha1", kind = "KubePrismConfig", port = 7445 }),
    yamlencode({
      apiVersion = "v1alpha1"
      kind       = "KubeletConfig"
      config     = yamldecode(file("${path.module}/kubelet-reservations.yaml"))
    }),
  ]
  cloud_provider_patches = [
    yamlencode({ apiVersion = "v1alpha1", kind = "KubeletConfig", extraArgs = { "cloud-provider" = "external" } }),
  ]
  cloud_provider_controlplane_patches = [
    yamlencode({ apiVersion = "v1alpha1", kind = "KubeTalosAPIAccessConfig", allowedRoles = ["os:reader"], allowedKubernetesNamespaces = ["kube-system"] }),
  ]
}

data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = var.controlplane_ips
  nodes                = coalesce(var.controlplane_nodes, var.controlplane_ips)
}
