## MODIFIED Requirements

### Requirement: Consumer-owned storage integration
The platform SHALL own Polaris installation, authentication and durable catalog database state, and SHALL run Polaris only in the `polaris` namespace; no tenant chart SHALL install it. Polaris SHALL reach storage through its own workload object identity, and the platform SHALL generate each tenant's catalog principal and deliver it through cross-namespace credential delivery. Tenants SHALL own warehouse registration and engine SQL catalog integration, and their engines SHALL read table files through their own workload object identities. The platform SHALL NOT register a tenant warehouse.

#### Scenario: Reconcile platform before a consumer
- **WHEN** the platform is reconciled without a tenant integration
- **THEN** Polaris is ready in `polaris` and no tenant catalog, warehouse or SQL reader exists

#### Scenario: Tenant registers its warehouse
- **WHEN** the gateway's registration job runs in `gateway-data` with its delivered principal
- **THEN** its catalog is registered against its own storage prefix, and no Polaris workload runs in a tenant namespace
