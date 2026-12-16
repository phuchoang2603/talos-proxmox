variable "env" {
  description = "Environment name (dev or prod)"
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.env)
    error_message = "env must be dev or prod."
  }

  validation {
    condition     = trimprefix(terraform.workspace, "talos-platform-") == var.env
    error_message = "TF_WORKSPACE must be talos-platform-<env> so one environment cannot plan against the other's state."
  }
}

variable "repo_url" {
  description = "Git repository Argo CD reconciles the platform from"
  type        = string
  default     = "https://github.com/phuchoang2603/talos-proxmox.git"
}

variable "public_domain" {
  description = "DNS zone the public hostnames of the platform live in"
  type        = string
  default     = "phuchoang.sbs"
}

variable "cluster_autoscaler_image" {
  description = "Cluster Autoscaler image matching Kubernetes 1.37."
  type        = string
  default     = null
}
