## MODIFIED Requirements

### Requirement: Argo CD-owned namespaces and secrets
The environment's Argo CD SHALL own Istio, the Cloudflare operator, CRDs and ClusterTunnel, and every other application. The `tenants` component SHALL own tenant namespaces, AppProjects and root Applications from the tenant inventory, and each platform component SHALL own its own namespace. The `argocd-post` chart SHALL own only Argo CD OIDC and tunnel access. No component SHALL own an object-key ExternalSecret except the Substrate snapshot key. No UI Gateway or HTTPRoute SHALL be rendered by the bootstrap chart.

#### Scenario: Fresh render ownership
- **WHEN** the platform charts are rendered for a fresh environment
- **THEN** `argocd-post` declares no namespace, and no Kubeflow object-key ExternalSecret exists

#### Scenario: UI publishing
- **WHEN** the environment tunnel routes reconcile
- **THEN** Argo CD and Grafana use their environment hostnames backed by ClusterIP Services, with management port-forward available
