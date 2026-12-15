## Purpose

Give every dev workload that touches object storage its own short-lived credentials, derived from its Kubernetes ServiceAccount, so no static object key exists in Git, Doppler or a Kubernetes Secret, except the one Substrate snapshot key.

## ADDED Requirements

### Requirement: Stable public service-account issuer
Each cluster SHALL issue ServiceAccount tokens under a stable HTTPS issuer URL that does not change when the cluster is rebuilt. Its OpenID discovery document and JWKS SHALL be reachable by the object store without trusting the cluster CA and without authentication.

#### Scenario: Discovery after rebuild
- **WHEN** dev is destroyed and re-provisioned
- **THEN** the issuer URL is unchanged, and its discovery document serves the new cluster's signing keys

### Requirement: Per-ServiceAccount object policy
The platform SHALL declare object access per ServiceAccount, as a list of bucket prefixes and read or write mode, in the tenant inventory for tenant workloads and in `apps/components/tenants/platform-object-access.yaml` for platform workloads. Foundation SHALL create exactly one object-store policy for each declared ServiceAccount. A workload SHALL receive no object access unless its ServiceAccount has a declared policy.

#### Scenario: Declared workload
- **WHEN** the gateway Spark ServiceAccount in `gateway-data` exchanges its projected token at the STS endpoint
- **THEN** it receives temporary credentials that can read and write only its declared prefixes

#### Scenario: Undeclared workload
- **WHEN** a ServiceAccount without a declared policy exchanges its token
- **THEN** the STS request is rejected

#### Scenario: Prefix outside scope
- **WHEN** a workload's temporary credentials access another workload's prefix
- **THEN** the object store denies the request

### Requirement: Short-lived credentials only
On dev RustFS, workloads SHALL obtain object credentials only through web-identity token exchange, using a projected token with a dedicated object-store audience. Credentials SHALL expire within the token and session lifetime and SHALL be refreshed by the client. Apart from the exceptions in `Static object-store credentials`, no static object access key SHALL exist for any workload or be stored in Doppler, Git or Kubernetes Secrets. Prod workload object identity is a later change.

#### Scenario: Token from another audience
- **WHEN** a workload presents its default API-server-audience token to the STS endpoint
- **THEN** the exchange is rejected

### Requirement: Static object-store credentials
The only static dev object-store credentials SHALL be the operator root credential that foundation uses and the Substrate snapshot key. Foundation SHALL create that key in `terraform/foundation/rustfs.tf`, limited to the `substrate/` prefix, and deliver it through the platform Doppler store, because the vendored Substrate charts cannot mount a projected token into the object-store plugin.

#### Scenario: No other static keys
- **WHEN** all applications are synced
- **THEN** no Kubernetes Secret and no Doppler config contains an object-store access key other than foundation's root credential and the Substrate snapshot key

#### Scenario: Substrate key scope
- **WHEN** the Substrate snapshot key accesses an object outside `substrate/`
- **THEN** the object store denies the request
