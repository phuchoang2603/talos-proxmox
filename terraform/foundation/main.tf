locals {
  doppler_project  = "talos-proxmox"
  hcp_organization = "phuchoang2603"
  environments = {
    dev  = "Development"
    prod = "Production"
  }

  tenants                = yamldecode(file("${path.module}/../../apps/components/tenants/values.yaml")).tenants
  platform_object_access = yamldecode(file("${path.module}/../../apps/components/tenants/platform-object-access.yaml"))
  postgres_backups       = yamldecode(file("${path.module}/../../apps/postgres-backups.yaml"))

  doppler_tenants = { for id, tenant in local.tenants : id => tenant.doppler if try(tenant.doppler, null) != null }

  consumer_tokens = merge([
    for key, doppler in local.doppler_tenants : {
      for env in keys(local.environments) : "${key}-${env}" => {
        key          = key
        platform_env = env
        project      = doppler.project
        config       = doppler.config[env]
      }
    }
  ]...)
}
