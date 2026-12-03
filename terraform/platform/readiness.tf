data "http" "apiserver_ready" {
  url             = "${local.kube.host}/readyz"
  ca_cert_pem     = local.kube.cluster_ca_certificate
  client_cert_pem = local.kube.client_certificate
  client_key_pem  = local.kube.client_key

  retry {
    attempts     = 90
    min_delay_ms = 5000
    max_delay_ms = 10000
  }

  lifecycle {
    postcondition {
      condition     = self.status_code == 200
      error_message = "kube-apiserver did not become ready."
    }
  }
}
