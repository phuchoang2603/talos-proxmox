## Context

The motivation is in proposal.md (Why). These facts shape the design:

- **Kubeflow** is a vendored, single-namespace render: every component runs in `ml`, which is also the gateway's ML namespace. Its pipeline images use CI run tags (`run-37518086931-1`). Tenant objects live in `apps/components/kubeflow/templates` (`profile.yaml`, `training-consumer.yaml`, `training-secret.yaml`, `pipeline-config.yaml`).
- **Object storage:** `terraform/foundation/rustfs*.tf` creates three RustFS users, `substrate`, `artifacts` and `gateway`, each covering several prefixes. `gateway` is read by six gateway charts. `artifacts` is read by Kubeflow and the gateway. The keys are copied into both the `talos-proxmox` and the gateway Doppler projects.
- **RustFS STS:** RustFS 1.0.x answers `AssumeRoleWithWebIdentity` at `minio.home.phuchoang.sbs`. Its OpenID provider settings are the `RUSTFS_IDENTITY_OPENID_*` environment variables. `CLAIM_NAME` and `CLAIM_PREFIX` map a token claim value onto a policy name (`crates/iam/src/federation/mapper.rs`).
- **Service-account issuer:** the dev issuer is `https://kubernetes.default.svc.cluster.local`, which nothing outside the cluster can resolve. Its JWKS is at `https://10.69.12.11:6443/openid/v1/jwks`, behind the cluster CA.
- **Doppler:** the `talos-proxmox` dev config has 61 keys. The gateway has 56 and the marketplace 15. Of those, the externally originated ones are Cloudflare, Proxmox, Tailscale, HCP, the RustFS root, the Dex login password, `GATEWAY_INTEGRATIONS_JSON`, and the OpenTofu outputs (kubeconfig, talosconfig). Everything else is internal: database, Redis and ClickHouse passwords, salts, cookie and signing keys, CA pools, OIDC client secrets for in-cluster clients, and LLM gateway API keys.
- **ESO** chart `2.15.0` supports generators (`Password`, `ClusterGenerator`), `PushSecret`, and the `kubernetes` provider.
- **Prod** is retired. Dev was rebuilt on 2026-11-27.

## Goals / Non-Goals

**Goals:**
- **One inventory** describes every tenant, and both foundation and the platform charts read it.
- **Native mechanisms:**
  - Argo CD AppProjects
  - Kubernetes ServiceAccount identity (STS web identity, JWT auth)
  - operator-generated credentials
  - ESO generators and the `kubernetes` provider
  - Kubeflow Profiles
  - Gateway API `allowedRoutes`
  - `TunnelBinding`s
- **No credential exists in two places,** and no static object key exists anywhere.

**Non-Goals:**
- **Hard multi-tenancy,** such as vCluster or per-tenant Argo CD.
- **Upstream kustomize references for Kubeflow.**
- **Prod GCS identity.** It returns with prod, using GCP Workload Identity Federation on the same issuer.
- **Marketplace tenant.** Deferred, see the proposal's Non-Goals.

## Decisions

### D1. One tenant inventory
`apps/components/tenants/values.yaml` holds an entry `tenants.<id>` with these fields:
- `repo`
- `namespaces`, a list of purposes, where `""` means the bare `<id>` namespace.
- `doppler`, optional: `{project, config: {dev, prod}, namespaces}`. It exists only for tenants with external secrets.
- `objectAccess`, a list of `{namespace, serviceAccount, prefixes, mode}`.
- `modelClients`, a list of `{namespace, serviceAccount, models, rateLimit: {requestsPerMinute, burst, tokensPerMinute}, screening?}`.
- `catalog`, optional: `{namespaces}`, the tenant namespaces that read the Polaris principal `polaris-<tenant>`.
- `secretShares`, optional: a list of `{from, to, secrets}` (see D5).
- `langfuse`, optional: `{project, namespace}`.
- `ml`, optional: `{namespace, owner}`.

Foundation reads the file with `yamldecode(file(...))`, and the `consumer_projects` local is deleted.

Platform workloads declare their `objectAccess` in `apps/components/tenants/platform-object-access.yaml`, next to the inventory: Kubeflow, Langfuse, Polaris, OpenMetadata and ClickHouse. Foundation reads both files, so there is one list per owner.

*Alternative:* a list in Terraform and a separate list in Helm. Rejected because the two drift.

### D2. Workload object identity
- **Issuer:** the shared `talos` module sets `KubeServiceAccountConfig.issuer` to `https://oidc-dev.phuchoang.sbs` in dev and `https://oidc.phuchoang.sbs` in prod. `KubeAuthenticationConfig` permits anonymous requests only on `/.well-known/openid-configuration` and `/openid/v1/jwks` (plus the health paths).
- **Discovery access:** the `cloudflare-tunnel` component binds `system:service-account-issuer-discovery` to `system:unauthenticated`. It publishes only those two paths with a path-regex `TunnelBinding` to `https://kubernetes.default.svc`.
- **Origin TLS:** cloudflared verifies the API server against the cluster CA, which trust-manager copies from `kube-root-ca.crt` into the tunnel's `originCaPool` Secret.
- **Substrate:** it uses the public issuer for its JWT provider and drops the pinned CA and token.
- **Effect:** the issuer is stable across rebuilds, and RustFS fetches the JWKS over public TLS.
- **RustFS:** it gets one OpenID provider: `CONFIG_URL` points at that issuer, `CLIENT_ID` is the audience `sts.rustfs`, `CLAIM_NAME=sub`, and `CLAIM_PREFIX` is empty.
- **Policies:** foundation creates one RustFS policy per declared ServiceAccount, named after its token `sub` (`system:serviceaccount:<ns>:<sa>`). The policy grants only that entry's prefixes.
- **Workloads:** each workload mounts a projected token with audience `sts.rustfs` and sets `AWS_WEB_IDENTITY_TOKEN_FILE`, `AWS_ROLE_ARN` (ignored by RustFS but required by some SDKs) and `AWS_ENDPOINT_URL_STS`. The standard AWS SDK credential chain then refreshes credentials itself. Spark, Flink and Iceberg use `WebIdentityTokenFileCredentialsProvider`, and KFP uses `fromEnv: true`.
- **Substrate snapshots:** the vendored `substrate` and `substrate-atelet` charts cannot mount a projected token into the object-store plugin. Substrate therefore keeps one foundation-created RustFS key, limited to `substrate/` and delivered through the platform Doppler store (`ac7e13a`). The admission policy that injected a token was removed in `8a214ed`.
- **Removed:** every `minio_iam_user`, `minio_iam_service_account` and `OBJECT_*_ACCESS_KEY_ID`, except `minio_iam_user.substrate_snapshots` and its `OBJECT_SUBSTRATE_*` keys.

*Alternatives:*
- **One static key per workload:** keeps rotation, storage and copy problems. Rejected.
- **Trusting the cluster CA in RustFS:** the CA changes on every rebuild. Rejected.
- **An admission policy that injects the token into Substrate:** reintroduces a mutating policy that the native-configuration sweep removed. Rejected until the charts expose the plugin's volumes.

*Gate:* task 1.1 proves on RustFS that a `sub` containing `:` maps to a policy, before anything else depends on it. If it fails, stop and decide with the user.

### D3. Where each secret comes from

| Kind | Source | Examples |
| --- | --- | --- |
| Externally originated | Doppler `talos-proxmox`, or the tenant project if declared | Cloudflare, Proxmox, Tailscale, HCP, RustFS root, Dex admin login, `GATEWAY_INTEGRATIONS_JSON` |
| OpenTofu outputs for operators | Doppler `talos-proxmox` | `KUBECONFIG`, `TALOSCONFIG` |
| Database credentials | CNPG: generated `<cluster>-app`, managed roles fed by ESO `Password` generator | every Postgres user |
| Kafka credentials | Strimzi `KafkaUser` | Kafka Connect, Flink |
| Other internal keys | ESO generator `ExternalSecret` in the consuming namespace | Redis and ClickHouse passwords, Langfuse salt and nextauth, cookie and signing keys, Dex client secrets |
| Internal CA pools | cert-manager `Issuer`/`Certificate` | Substrate CA pools |
| Keys protecting retained data | ESO generator, then `PushSecret` to Doppler, then read back | none in dev today |
| Substrate snapshot key | Foundation (`rustfs.tf`) into Doppler `talos-proxmox` | `OBJECT_SUBSTRATE_ACCESS_KEY_ID`, `OBJECT_SUBSTRATE_SECRET_ACCESS_KEY` (dev) |

- **Dex clients:** each in-cluster OIDC client secret (oauth2-proxy, Langfuse, OpenMetadata, RustFS console) comes from one generator `ExternalSecret` in `auth`. The client namespace receives it through a platform `kubernetes` store (see D5).
- **What Doppler keeps:** the dev `talos-proxmox` config drops to about 15 keys. The gateway keeps one only if `GATEWAY_INTEGRATIONS_JSON` stays externally owned.

*Alternative:* keep generating secrets in foundation with `random_password` and writing them to Doppler. Rejected, because it is the copying and sprawl being removed.

### D4. Model gateway auth with ServiceAccount tokens
- **Authentication:** agentgateway JWT authentication verifies projected tokens with audience `llm-gateway` against the in-cluster JWKS (`https://kubernetes.default.svc/openid/v1/jwks`). The issuer is the D2 issuer.
- **Authorization:** an `AgentgatewayPolicy` per `modelClients` entry matches `sub`, and its rate limit is keyed on `sub`.
- **Clients:** gateway clients (RAG, benchmark, analyst UI) mount the token and send it as the bearer credential.
- **Agents:** the Substrate egress gateway mints an actor JWT (`sub` `actor/<atespace>/<name>`, audience `llm-gateway`) and injects it into the agents' model calls. The gateway validates it with a second JWT provider (the Substrate actor issuer), and the `modelClients` entry with `atespace` matches that subject prefix.
- **Removed:** every `LLM_GATEWAY_*_API_KEY`.

### D5. Cross-namespace delivery
Platform to tenant: one `SecretStore` per platform source, named after the source service (`langfuse`, `polaris`), using the ESO `kubernetes` provider. A `kubernetes` store has one `remoteNamespace`, so one store cannot read both services. The `tenants` chart renders each store in every tenant namespace the inventory lists for that service (`langfuse.namespace`, `catalog.namespaces`), gated by `platformServices.<name>`. ESO requires a namespaced store's ServiceAccount to live in the store's namespace, so each consuming namespace gets a reader ServiceAccount `<source>-reader`. The source namespace gets a `Role` whose `resourceNames` are that tenant's Secrets (`langfuse-<tenant>`, `polaris-<tenant>`) and a `RoleBinding` whose subject is that consuming ServiceAccount.

Tenant to tenant: each `secretShares` entry `{from, to, secrets}` renders, in namespace `to`, a `SecretStore` named `from` with the same provider shape and a reader ServiceAccount `<from>-reader`. In namespace `from` it renders a `Role` `<to>-<from>-reader` whose `resourceNames` are `secrets`, and a `RoleBinding` to that ServiceAccount. No other cross-namespace Secret read is rendered.

The source Secrets are ESO generator outputs in `langfuse`, `polaris` and the tenant namespaces named by `secretShares.from`. Langfuse headless init (`LANGFUSE_INIT_*`) reads its project keys from the same Secret.

### D6. Tenants chart
For each tenant, the chart renders:
- **Namespaces:** labelled for ambient, pod security, and `platform.phuchoang.sbs/tenant=<id>`. A purpose listed in `namespaceProfiles` takes its Pod Security level instead of `restricted`, and such a namespace is not enrolled in ambient. Only the `agents` purpose may be privileged, for Substrate worker pods.
- **Profile:** a Kubeflow `Profile` for `ml`.
- **ResourceQuotas.**
- **Doppler store,** if declared: an ExternalSecret in `operators` that copies `ESO_<TENANT>_DOPPLER_TOKEN` out of the platform store, plus a `ClusterSecretStore` named `doppler-<id>`. That store's conditions are the tenant label plus the inventory's Doppler namespaces.
  - *Alternative:* a namespaced store per namespace, fed through a `kubernetes` provider hop. Rejected: it takes seven objects per namespace for the same boundary, because a namespaced store can't reference a token in another namespace.
- **D5 stores:** rendered only once the platform service exists (`platformServices.<name>`).
- **AppProject:** sources limited to its repo, `sourceNamespaces: [<id>]`, destinations limited to its namespaces, an empty `clusterResourceWhitelist`, and a `namespaceResourceBlacklist` covering `SecretStore`, `ResourceQuota` and `LimitRange`.
- **Root Application:** named `root`, in namespace `<id>`, pointing at `<repo>` revision `deploy/<env>`, path `infra/argocd/app-of-apps`, values `values-<env>.yaml`.

Argo CD runs with `application.namespaces: '*'`, which is the native "Applications in any namespace" feature. Each AppProject's `sourceNamespaces` is the boundary, so a tenant's child Applications live in its primary namespace and never in `argo-cd`.

The platform `doppler` `ClusterSecretStore` excludes tenant-labelled namespaces. `terraform/platform/external-secrets.tf` creates only the platform token Secret.

### D7. Namespaces, Kubeflow, shared services
- **Namespaces:**
  - platform: `kubeflow`, `kserve`, `openmetadata`, `polaris`, `langfuse`, `llm-gateway`, `models`
  - tenants: `gateway`, `gateway-data`, `gateway-ml` (a Profile), `gateway-llm`, `gateway-agents` (privileged, outside the mesh)
- **Kubeflow:** vendored, re-rendered from `kubeflow/manifests` `26.10.0` in multi-user mode with release image tags. It keeps the measured memory patches. Profile namespace labels come from the profile controller config. `ClusterTrainingRuntime` read access goes into an aggregate `kubeflow-edit` role. User identity comes from oauth2-proxy through the header mapping in `auth`.
- **New components:**
  - `langfuse`: upstream chart with external CNPG, ClickHouse and Redis.
  - `llm-gateway`: Gateway with tenant-label `allowedRoutes`, model backends, and JWT, rate-limit, PII and screening policies.
  - `models`: `LLMInferenceService`s and the local model cache.
  - `polaris`
- **Moved:** OpenMetadata to `openmetadata`.
- **Observability:** Grafana sidecars and vmagent select all namespaces.

### D8. Consumer repositories (each its own change)
**Gateway:**
- **Charts:** collapse to `gateway`, `gateway-data`, `gateway-ml` and `gateway-llm`.
- **Removed:** Langfuse, the gateway and models, Polaris, the `ClusterSecretStore`s and `ClusterTunnel`s, `project.yaml`, and the roots.
- **Credentials:**
  - Every password comes from CNPG or Strimzi, or from an ESO generator in the consuming namespace.
  - S3 clients use web identity.
  - Model calls use ServiceAccount tokens.

**Marketplace:** deferred, see Non-Goals.

## Risks / Trade-offs

- **RustFS policy names may not accept `:`.** → Gate task 1.1. If they don't, the spike checks whether `CLAIM_PREFIX` combined with a namespaced ServiceAccount naming scheme is enough. If neither works, stop.
- **The public issuer endpoint publishes only signing public keys.** → Only the two discovery paths are routed. Every other API path through that hostname returns 404 at the tunnel.
- **Generated secrets change on every rebuild.** → Intended, because dev data is wiped too. Retained-data keys use `PushSecret` (D3).
- **Clients without a web-identity provider,** such as an older ClickHouse S3 disk or OpenMetadata. → Each is listed in task 4.6. Where a client can't use web identity, the change stops and reports it instead of adding a static key.
- **Platform and tenant PRs must land together.** → Wipe dev once, after all three repositories are merged.

## Migration Plan

1. Run gate 1.1 by hand on RustFS with a dev ServiceAccount token.
2. Merge the platform PRs in task order. Lint and render pass at each step.
3. Merge the gateway change.
4. Delete the internal Doppler keys and the tenant projects that are no longer needed. Delete the RustFS users.
5. Destroy and re-provision dev, then verify every scenario.
6. There is no rollback. Revert and re-provision if needed.

## Open Questions

- Should `GATEWAY_INTEGRATIONS_JSON` stay externally owned? If it does, the gateway keeps a minimal Doppler project. If not, the gateway needs none. Either way the design and tasks are the same.
- Multiple Langfuse projects through the admin API when a second tenant needs Langfuse.

## Object-store client support

Checked on 2026-11-27 against upstream source, docs and POMs. **Verified** means read in source or docs. **Unverified** means not confirmed and needs a runtime check. Clients without a version pinned in this repo are marked `not pinned here`.

| Client | Pinned version | Web identity from token file | Custom STS endpoint | Requires `AWS_ROLE_ARN` | Refreshes before expiry | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| Spark 4.0.x (S3A, Hadoop 3.4.1, SDK v2 2.25.53) | Runtime not pinned here. Operator chart `spark-kubernetes-operator` 1.9.0 (`apps/components/spark-operator/Chart.yaml`) | Needs explicit `fs.s3a.aws.credentials.provider` | No. SDK predates `AWS_ENDPOINT_URL_STS` (2.28.1) | Yes (SDK reads it) | Yes, 5 min prefetch | **Fails** |
| Spark 4.1.x (S3A, Hadoop 3.4.2, SDK v2 2.29.52) | Same as above | Needs explicit provider | Yes via `AWS_ENDPOINT_URL_STS` (SDK ≥ 2.28.1). Unverified at runtime | Yes | Yes, 5 min prefetch | Passes, unverified at runtime |
| Flink 1.16 (`flink-s3-fs-hadoop`, AWS SDK v1) | Runtime not pinned here. Operator chart 1.16.1 (`apps/components/flink-operator/values.yaml`) | Unverified | **No.** SDK v1 has no service endpoint env var | Unverified | Unverified | **Fails** |
| Flink 2.3 (`flink-s3-fs-native`, SDK v2 2.41.34) | Runtime not pinned here | Via `DefaultCredentialsProvider`. Not documented for web identity | Yes via SDK ≥ 2.28.1. Unverified at runtime | Yes | Yes, SDK default | Passes, unverified at runtime |
| Iceberg (REST clients, `S3FileIO`) | Iceberg 1.12.0, latest stable, 2026-09-30 | Via SDK v2 default chain | Unverified. No Iceberg STS endpoint setting found | Unverified | Unverified | Unverified |
| ClickHouse S3 disk | Server version not pinned here. Operator `altinity-clickhouse-operator` 0.27.4 (`apps/components/clickhouse-operator/Chart.yaml`) | Yes, with `use_environment_credentials` | Fixed in 26.11.1.884 (PR #126761). Earlier versions ignore `AWS_ENDPOINT_URL_STS` | Yes | Unverified | **Fails before 26.11.1.884** |
| KFP API server, driver, launcher (Go SDK v2) | KFP `appVersion` 2.17.1 (`apps/components/kubeflow/templates/pipeline-config.yaml`). Target Kubeflow 26.10.0 | Yes, `fromEnv: true` uses the default chain | Yes via `AWS_ENDPOINT_URL_STS`. Verified | Read from env (`AWS_ROLE_ARN`). Verified | Cache refreshes at expiry (`ExpiryWindow` 0). Web-identity window unverified | Passes, with unverified items |
| KFP UI artifact proxy | Same as above | Only for AWS S3 hostnames (`isAWSS3Endpoint` in `frontend/server/minio-helper.ts`). Other endpoints need static keys | No | Not used | Not used | **Fails** for RustFS. The UI has no key, so RustFS artifact previews are unavailable |
| Langfuse | Not deployed. Latest stable `v4.88.0`, 2026-11-26 | Unverified. Event-upload keys are optional and the blob allow-list mentions web identity | Unverified. No Langfuse STS setting found | Unverified | Unverified | Unverified |
| OpenMetadata | Chart 2.1.1, app 2.1.1, OpenSearch 3.10.1 (`apps/components/openmetadata/Chart.yaml`) | Unverified | Unverified | Unverified | Unverified | Unverified |
| Polaris (server identity) | Not deployed. Latest stable 1.9.0, 2026-11-14. AWS SDK v2 2.57.11 | Yes, standard SDK chain. IRSA documented | Yes, per-storage `stsEndpoint` | Unverified | Unverified | Passes for server identity |
| Substrate | Chart `substrate` 1.0.1 (`apps/components/substrate/Chart.lock`) | Not found. Repo passes static `AWS_ACCESS_KEY_ID` (`apps/components/substrate/values.yaml`) | Not found | Not found | Not found | **Not confirmed** |

Notes:
- **Spark and Flink:** Hadoop 3.4.1 pins SDK 2.24.6 in its POM (`hadoop-project/pom.xml`). Hadoop 3.4.2 pins 2.29.52. Hadoop 3.5.0 pins 2.35.4. HADOOP-19535 landed in 3.5.0 and is not in 3.4.x ([Jira](https://issues.apache.org/jira/browse/HADOOP-19535)). Flink 1.16's plugin uses Hadoop shaded and SDK v1 ([POM](https://raw.githubusercontent.com/apache/flink/release-1.16/flink-filesystems/flink-s3-fs-hadoop/pom.xml)).
- **ClickHouse:** The bug was that the web-identity STS call ignored `AWS_ENDPOINT_URL_STS` ([issue #110699](https://github.com/ClickHouse/ClickHouse/issues/110699)).
- **KFP:** `fromEnv` skips the secret and calls `awsconfig.LoadDefaultConfig` ([object_store.go](https://raw.githubusercontent.com/kubeflow/pipelines/master/backend/src/v2/objectstore/object_store.go)). `AWS_ENDPOINT_URL_STS` is read per service ([aws-sdk-go-v2 env_config.go](https://raw.githubusercontent.com/aws/aws-sdk-go-v2/main/config/env_config.go)).
- **Java SDK v2:** The default chain reads `AWS_WEB_IDENTITY_TOKEN_FILE` and `AWS_ROLE_ARN` ([credentials chain](https://docs.aws.amazon.com/sdk-for-java/latest/developer-guide/credentials-chain.html)). Prefetch is 5 min and stale time is 1 min ([WebIdentityTokenFileCredentialsProvider.java](https://raw.githubusercontent.com/aws/aws-sdk-java-v2/master/core/auth/src/main/java/software/amazon/awssdk/auth/credentials/WebIdentityTokenFileCredentialsProvider.java)). Service-specific endpoint variables arrived in 2.28.1 ([changelog summary](https://github.com/aws/aws-sdk-java-v2/blob/master/changelogs/2.28.x-CHANGELOG.md)). The [SDK guide](https://docs.aws.amazon.com/sdkref/latest/guide/feature-ss-endpoints.html) lists Java 2.x as supported and Java 1.x as not.
- **Polaris:** The server uses the standard SDK chain. It takes a per-storage `stsEndpoint` ([1.9.0 docs](https://polaris.apache.org/releases/1.9.0/configuration/configuring-polaris-for-production/configuring-aws-s3-cloud-storage-specific/)). SDK version is from [libs.versions.toml](https://raw.githubusercontent.com/apache/polaris/apache-polaris-1.9.0/gradle/libs.versions.toml).
- **Langfuse:** Event-upload keys are optional, and the blob allow-list notes that web-identity S3 exports call STS through the same host check ([env.ts](https://raw.githubusercontent.com/langfuse/langfuse/main/packages/shared/src/env.ts)). The [blob-storage docs](https://langfuse.com/self-hosting/deployment/infrastructure/blobstorage) describe IAM-role access without naming a web-identity token file.
- **Substrate:** The values grep found `storageBackend: s3` and no web-identity or STS key. The repo's values pass static keys, which stay as the documented exception in D2.
- **Not confirmed:** OpenMetadata's S3 path and the Iceberg SDK version need a direct read at the pinned version.
