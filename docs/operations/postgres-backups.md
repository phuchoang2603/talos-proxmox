# Postgres backups

[Documentation home](../../README.md) · [GitOps architecture](../architecture/gitops.md)

CloudNativePG clusters on dev archive WAL and take a daily base backup to RustFS through the Barman Cloud plugin. The plugin authenticates with the pod's projected ServiceAccount token (audience `sts.rustfs`), so no object store keys exist. Prod has no Postgres backups until its object store identity is defined.

## Opt a cluster in

1. Add `{namespace, name}` to `apps/postgres-backups.yaml`. Foundation grants the cluster's ServiceAccount read/write on `<namespace>/` in the backup bucket; the user runs the foundation apply.
2. Copy the component's `templates/postgres-backup.yaml` (an `ObjectStore` and a daily `ScheduledBackup`) and add the `plugins` and `projectedVolumeTemplate` block from an existing `Cluster`, gated on `.Values.postgresBackup`.
3. `devenv tasks run repo:lint` fails if a rendered `Cluster` lacks the block, its `ObjectStore`, or its registry entry.

Before moving on, check `kubectl get cluster <name> -o jsonpath='{.status.conditions}'` shows `ContinuousArchiving=True` and `kubectl get backup` shows a completed backup. A cluster that cannot archive keeps its WAL in `pg_wal` and can fill a small PVC.

## Point-in-time recovery

Recover into a new Cluster; the original is never rewound in place. For an Argo-managed cluster, delete the Cluster and its PVCs, then sync a variant whose `bootstrap` is:

```yaml
bootstrap:
  recovery:
    source: origin
    recoveryTarget:
      targetTime: "2026-12-15 03:00:00+00"
externalClusters:
  - name: origin
    plugin:
      name: barman-cloud.cloudnative-pg.io
      parameters:
        barmanObjectName: <cluster-name>
        serverName: <cluster-name>
```

The recovered cluster still needs the `projectedVolumeTemplate` block. Once the recovered cluster is healthy, remove the `recovery` bootstrap and `externalClusters` from the manifest.

## Server name rotation

A recovered cluster must archive under a different `serverName` than the one it recovered from (`<name>-r1`, `<name>-r2`), otherwise Barman refuses to archive over the existing prefix. Set `parameters.serverName` on its `plugins` entry.

## Caveats

- Logical replication slots are not restored. Debezium on `payment-gateway-pg` must re-snapshot after a recovery.
- Retention is 7 days, applied by Barman; the bucket is unversioned, so expired backups are gone.
