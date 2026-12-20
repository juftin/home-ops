# CNPG migration — Authentik PostgreSQL

Authentik's PostgreSQL is the fail-closed upstream for every protected app. This runbook moves it from the chart's embedded single-instance PostgreSQL (on a Longhorn volume) to a 3-instance CloudNativePG cluster with quorum-based synchronous replication, per HA plan decision D3 (Authentik first, then Camply; Lunch Money and AgentsView stay Longhorn-only unless a drill shows a gap).

## Current backup configuration

Authentik and Camply use the Barman Cloud plugin to send base backups every six hours and
archive WAL continuously to SeaweedFS. Backup settings live in each namespace's
`ObjectStore`, `Cluster.spec.plugins`, and `ScheduledBackup`. The object stores retain seven
days of backups, and the daily Longhorn volume snapshots run separately.

For recovery, create a separate CNPG cluster with `bootstrap.recovery.source` and an
`externalClusters[].plugin` reference to the same `ObjectStore`. Set the source plugin's
`serverName` to `authentik-cnpg` or `camply-cnpg-production` to select the existing archive.
Use the [CNPG point-in-time recovery guide](https://cloudnative-pg.io/docs/current/recovery/)
to select a recovery target. Prometheus exposes the archive's recovery window and latest
backup via the `barman_cloud_cloudnative_pg_io_*` metrics.

## Local PostgreSQL storage

Camply and Authentik use `longhorn-cnpg-local`. Each instance has one Longhorn
`strict-local` data replica on the same node as its PostgreSQL pod. Required pod
anti-affinity on the hostname keeps the three PostgreSQL instances on separate nodes.
CloudNativePG provides synchronous replication and quorum-aware failover. The Longhorn
CSI snapshot class and Barman Cloud recovery path continue to apply.

A failed disk or node takes its database instance out of service. CloudNativePG can
serve from a surviving instance and rebuild the lost standby once a third eligible node
is available. A volume tied to failed hardware cannot simply be attached on another node.

For a planned node drain, check the health of both databases and switch any primary off
the node first. Use CloudNativePG's [local-storage maintenance procedure](https://cloudnative-pg.io/docs/1.31/kubernetes_upgrade/)
when the existing volume will be reused. The default Longhorn drain policy can block
evictions when a node holds a volume's last replica. For a temporary, in-place node reboot,
Longhorn's `allow-if-replica-is-stopped` policy allows a drain once the local volumes are
detached. Apply it only for the maintenance window and restore the previous policy
afterward. Check other volumes with a single copy before changing that cluster-wide setting.

To change an existing cluster's storage class, update the Cluster in Git first. Run a
fresh Barman backup, rebuild one standby at a time, and wait for three ready instances
before proceeding. Set the old PV's reclaim policy to `Retain` and verify that setting before
using `kubectl cnpg destroy CLUSTER INSTANCE`. The old PV is then released while CloudNativePG
provisions a new claim. Switch to a rebuilt standby before replacing the original
primary. Verify pod-to-volume placement, synchronous replication, and successful CSI and
Barman backups before deleting the released volumes.

## Original staging (deployed by the operator PR)

- CloudNativePG operator in `cnpg-system` (2 replicas, leader-elect, `minAvailable: 1` PDB).
- `Cluster/authentik-cnpg` in the `authentik` namespace: 3 instances, 8Gi `longhorn` volumes, `synchronous: {method: any, number: 1, failoverQuorum: true}`, PodMonitor enabled. It starts **empty** — Authentik still uses the embedded PostgreSQL. Nothing user-facing changes in this stage.
- `ScheduledBackup/authentik-cnpg-volume-snapshot`: daily 01:30 volume snapshots via the `longhorn` `VolumeSnapshotClass`. WAL archiving via the barman-cloud plugin to the SeaweedFS backupstore is a follow-up; snapshots on Longhorn volumes are the staged backup until then.

## Cutover (separate PR, maintenance window)

The cutover is deliberately a second change so the staged cluster can be verified empty-to-healthy before any data moves. Authentik reaches its database purely from environment (`AUTHENTIK_POSTGRESQL__HOST/NAME/USER/PASSWORD` in the `authentik-env`/`authentik-db` ExternalSecrets), so the flip is small.

1. **Verify the staged cluster**: `kubectl -n authentik get cluster authentik-cnpg` shows 3 ready instances across 3 nodes; `kubectl -n cnpg-system get pods` shows the operator; a manual `ScheduledBackup` (or the first scheduled run) completes and a test restore into a scratch PVC succeeds.
2. **Check versions**: record the source PostgreSQL major version (`SELECT version();` on the embedded instance) and the CNPG image major. The migration below uses dump/restore, which tolerates a major-version difference; do not use logical replication unless majors match.
3. **Dump**: from a maintenance pod or the embedded primary, take `pg_dump` of the `authentik` database (custom format). Authentik is briefly unavailable only if writes must stop for a consistent final dump — plan the window accordingly.
4. **Restore** into the CNPG cluster as the `authentik` owner (credentials in the generated `authentik-cnpg-app` secret): `pg_restore --no-owner --role=authentik` after creating the extensions Authentik needs. Verify table counts and that Authentik version/migration state matches the source.
5. **Flip env in Git** (the cutover PR):
   - `externalsecret.yaml`: `AUTHENTIK_POSTGRESQL__HOST: authentik-cnpg-rw`; password source switches to the CNPG-generated `authentik-cnpg-app` secret (`password` key) instead of the 1Password-sourced `authentik-db` key. Keep the 1Password fields untouched for rollback.
   - `values.yaml`: `postgresql.enabled: false` (retire the embedded instance in the same sync).
6. **Verify**: Authentik server/worker pods Ready on the new host, sign-in works, protected apps authorize, `authentik-cnpg-rw` stays primary. Test failover by deleting the primary pod and confirming quorum promotion without writes being acknowledged by only one node.
7. **Rollback window**: keep the embedded PostgreSQL claim (`data-authentik-postgresql-longhorn`, `Prune=false` via its existing annotations where applicable) and the `authentik-db` secret until the new path has soaked. Rollback is reverting the cutover PR (env host + `postgresql.enabled`) — the old data is stale by however long the new cluster served writes, so roll back only within the window or accept a reverse dump/restore.

## Follow-ups

- Delete the retained embedded PostgreSQL claim after the rollback window closes.
