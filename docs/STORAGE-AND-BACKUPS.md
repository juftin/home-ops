# Storage, Backups & Disaster Recovery

Each Talos node mounts a dedicated 1 TB NVMe data disk at `/var/mnt/storage` (exposed to kubelet via
`rshared` `extraMounts`). All stateful workloads run on [Longhorn](https://longhorn.io/),
[SeaweedFS](https://github.com/seaweedfs/seaweedfs), or [CloudNativePG](https://cloudnative-pg.io/).

## Storage Classes

| StorageClass           | Replicas / Locality                           | Backup / Snapshot Schedule                                                                      | Used For                                                                                                       |
| ---------------------- | --------------------------------------------- | ----------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- |
| `longhorn` *(default)* | 3 replicas (`replicaSoftAntiAffinity: false`) | `default` group: `snapshot-6h` (keep 4), `snapshot-daily` 03:00 UTC (keep 7), cleanup 03:30 UTC | Live app homes, small DBs (`agentsview`, `lunchmoney`, `camply-dev`), Valkey, `ntfy`, `homeassistant`, `radar` |
| `longhorn-backup`      | 1 replica (`dataLocality: best-effort`)       | `backup-only` group: `backup-daily` 02:30 UTC (keep 7) to SeaweedFS S3                          | Cold/bulk data: `herdr` & `t3code` workspaces, `VMSingle` (`50Gi`), `VLSingle` (`20Gi`)                        |
| `longhorn-cnpg-local`  | 1 replica (`dataLocality: strict-local`)      | CNPG dual backup (CSI snapshot + Barman Cloud WAL/base backup to SeaweedFS)                     | 3-instance CloudNativePG clusters (`authentik-cnpg`, `camply-cnpg`)                                            |
| `node-local`           | 1 (host-path, non-default)                    | None                                                                                            | Scratch/ephemeral volumes only (`/var/mnt/storage/local-path-provisioner`)                                     |

Key defaults in
[`longhorn/values.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/longhorn-system/longhorn/values.yaml):

- `nodeDownPodDeletionPolicy: delete-both-statefulset-and-deployment-pod` lets Kubernetes force-delete
  stuck pods and reattach 3-replica `longhorn` volumes on surviving nodes after node loss.
- `longhorn-backup` trades live failover for 1× disk usage and lower 2.5 GbE replication traffic;
  permanent node/disk loss requires a manual restore (RPO ≤ 24h).
- ArgoCD uses `ServerSideApply=true` and ignores PVC `/spec/volumeName` so bindings survive syncs.
- Longhorn UI is available at `https://longhorn.${SECRET_DOMAIN}` behind Authentik admin SSO.

```sh
kubectl get storageclass,pv,pvc -A
kubectl -n longhorn-system get volumes,replicas,recurringjobs
talosctl --nodes 192.168.1.55 mounts | grep /var/mnt/storage
```

## SeaweedFS Backupstore

[`seaweedfs-backupstore`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/longhorn-system/seaweedfs-backupstore/values.yaml)
runs an in-cluster S3 store in `longhorn-system`: 3 masters (`1Gi longhorn`), 3 volume servers
(`/var/mnt/storage/seaweedfs`, replication `"001"` = 2 copies across nodes), and 1 filer
(`5Gi longhorn`) serving bucket `longhorn-backups` at
`http://seaweedfs-backupstore-s3.longhorn-system.svc.cluster.local:8333`.

It backs both Longhorn `backup-daily` (`s3://longhorn-backups@us-east-1/`) and CloudNativePG Barman
Cloud archives. Off-site S3/R2 replication is currently deferred: cluster-local RF2 backups protect
against single-node/disk loss and accidental deletion, not full-site loss.

### Restoring a `longhorn-backup` Volume

Because `storageClassName` and PV bindings are immutable, restoring creates a new volume and PVC:

1. Find the backup URL:

   ```sh
   kubectl -n longhorn-system get backup.longhorn.io
   kubectl -n longhorn-system get backup.longhorn.io <name> -o jsonpath='{.status.url}{"\n"}'
   ```

2. Restore the backup into a new volume (via the Longhorn UI or a `StorageClass` / `Volume` CR
   referencing `fromBackup`).

3. Bind a new PVC to the restored volume, update `existingClaim` in Git, and verify data parity
   before removing the old claim.

## CloudNativePG (PostgreSQL)

The CloudNativePG operator (`cnpg-system/cloudnativepg`, 2 replicas, PDB `minAvailable: 1`) manages
two 3-instance synchronous clusters with required node anti-affinity on `longhorn-cnpg-local`:

- `authentik/authentik-cnpg` (`8Gi`): CSI snapshot `01:30 UTC` daily; Barman Cloud base backup every
  6h (`:00`) + continuous WAL archiving (`7d` retention, `serverName: authentik-cnpg`).
- `camply/camply-cnpg` (`10Gi`): CSI snapshot `01:45 UTC` daily; Barman Cloud base backup every 6h
  (`:15`) + continuous WAL archiving (`7d` retention, `serverName: camply-cnpg-production`).

Each cluster replicates synchronously (`method: any`, `number: 1`, `failoverQuorum: true`), so
PostgreSQL handles quorum failover without double-replicating at the Longhorn layer. Prometheus
exposes backup health via `barman_cloud_cloudnative_pg_io_*`.

- **Point-in-time recovery (PITR)**: Create a separate CNPG `Cluster` with
  `bootstrap.recovery.source` and an `externalClusters[].plugin` entry pointing at the same
  `ObjectStore` and `serverName` (`authentik-cnpg` or `camply-cnpg-production`). See the
  [CNPG recovery docs](https://cloudnative-pg.io/docs/current/recovery/).
- **Planned node drain**: Switch any primary off the node first. Because `longhorn-cnpg-local`
  volumes have 1 replica, Longhorn's default drain policy blocks eviction when the node holds the
  sole replica; for a temporary in-place reboot, switch to `allow-if-replica-is-stopped` only for
  the maintenance window and restore the previous setting afterward. See CNPG's
  [local-storage maintenance guide](https://cloudnative-pg.io/docs/current/kubernetes_upgrade/).

## Snapshots & VolSync

- `snapshot-controller` (`kube-system`) provides CSI `VolumeSnapshot` CRDs used by CloudNativePG.
- `VolSync` (`kube-system`) is available for any future `node-local` (`copyMethod: Direct`) or
  cross-cluster PVC backups. Do not configure VolSync on Longhorn PVCs that already use Longhorn
  recurring backups.

## Disaster Recovery

### etcd Snapshots

An etcd snapshot captures control-plane API state (including Secrets), not PVC data. Treat
snapshots as secret-equivalent and copy them off the operator host. Do not run `talosconfig` inside
an in-cluster `CronJob`.

```sh
# Defaults: NODE_IP=192.168.1.55 SNAPSHOT_DIR=<repo>/etcd-snapshots RETENTION_DAYS=14
task talos:etcd-snapshot
```

Example operator-host cron entry:

```cron
0 4 * * * cd /path/to/home-ops && mise exec -- task talos:etcd-snapshot
```

To restore etcd on a rebuilt control plane, verify `etcd` is in `Preparing` state
(`talosctl -n <IP> service etcd`), then run:

```sh
talosctl -n <IP> bootstrap --recover-from=<snapshot-file>
```

If `talosctl etcd snapshot` could not run on a degraded node, copy `/var/lib/etcd/member/snap/db`
and add `--recover-skip-hash-check`. Remaining control planes join automatically; regenerate
`kubeconfig` and let ArgoCD reconcile forward.

### Full Cluster Rebuild

1. Restore `age.key` from 1Password and check out `juftin/home-ops`.
2. Boot replacement hardware from the Talos Image Factory ISO, update disk IDs/MACs in
   `talos/talconfig.yaml` if needed, and run `task bootstrap:talos` (see [Talos](TALOS.md)).
3. Run `task bootstrap:apps` (see [Cluster Bootstrap](BOOTSTRAP.md)). ArgoCD reconciles all
   workloads in sync-wave order.
4. Restore stateful data (CNPG clusters from Barman Cloud/snapshots, Longhorn volumes, and any
   non-replicated app data).
5. If cluster PKI changed, run `task encrypt` and commit `secrets/kubeconfig.enc.yaml`.

### Break-Glass Access

- **Authentik**: See [Break-Glass Recovery](AUTHENTICATION.md#break-glass-recovery-akadmin) for
  `akadmin` recovery links and direct port-forwarding.

- **PostgreSQL (`psql`)**:

  ```sh
  kubectl -n authentik exec authentik-cnpg-1 -c postgres -- psql -U postgres
  kubectl -n camply exec camply-cnpg-1 -c postgres -- psql -U postgres
  ```

## Migrating Legacy Docker Appdata over NFS

When importing cold data from the Ubuntu host (`192.168.1.3`), export `/media/nas` (rw) and
`~/docker/homelab/appdata` (ro) strictly to the three Talos node IPs:

```sh
(
  set -eu
  legacy_appdata="$HOME/docker/homelab/appdata"
  test "$(id -un)" = juftin
  findmnt --mountpoint /media/nas
  test -d "$legacy_appdata"
  sudo apt-get install nfs-kernel-server

  export_options="sync,subtree_check,all_squash,anonuid=$(id -u),anongid=$(id -g)"
  nas_options="rw,$export_options,mountpoint"
  appdata_options="ro,$export_options"
  sudo mkdir -p /etc/exports.d
  sudo tee /etc/exports.d/app-transfers.exports >/dev/null <<EOF
/media/nas 192.168.1.55($nas_options) 192.168.1.179($nas_options) 192.168.1.154($nas_options)
$legacy_appdata 192.168.1.55($appdata_options) 192.168.1.179($appdata_options) 192.168.1.154($appdata_options)
EOF
  sudo exportfs -rav
)
```

Allow TCP 2049 only from those three node IPs. For root-owned Docker volumes, archive with `sudo tar`
preserving numeric ownership before importing into an empty PVC with
[`docs/examples/appdata-import-job.yaml`](examples/appdata-import-job.yaml):

```sh
(
  set -eu
  umask 077
  app_name=my-app
  source_dir="$HOME/docker/homelab/appdata/$app_name"
  transfer_dir="/media/nas/app-transfers/$app_name"
  mkdir -p -- "$transfer_dir"
  partial="$(mktemp "$transfer_dir/$app_name.XXXXXXXX.tar.partial")"
  trap 'rm -f -- "$partial"' EXIT
  sudo tar --create --file=- --numeric-owner --directory="$source_dir" . > "$partial"
  tar --list --file="$partial" >/dev/null
  archive="${partial%.partial}"
  mv -- "$partial" "$archive"
  sha256sum -- "$archive"
)
```

Steps: stop the legacy app, copy the example Job into the target app directory with `subPath`,
`ARCHIVE_NAME`, `ARCHIVE_SHA256`, and empty destination PVC name, verify Job completion and logs,
remove the temporary Job, then start the app in a new sync and verify before deleting source data.
