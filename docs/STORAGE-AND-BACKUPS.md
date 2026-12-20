# Storage, Backups & Disaster Recovery

## Storage Architecture

The cluster uses node-local NVMe storage provisioned dynamically by `local-path-provisioner` (`kubernetes/workloads/kube-system/local-path-provisioner/`):

- **Default StorageClass**: `node-local` (`storageClass.defaultClass: true`).
- **Host path**: `/var/mnt/storage/local-path-provisioner` (backed by the dedicated 1 TB NVMe mounted via `machineDisks` in [`talos/talconfig.yaml`](https://github.com/juftin/home-ops/blob/main/talos/talconfig.yaml)).
- **Binding behavior**: `node-local` PVs are pinned to the node where they are created. Stateful single-replica workloads use `strategy: Recreate` so pods cleanly release volumes before a new pod starts.
- **ArgoCD PVC preservation**: `kubernetes/argocd/applicationset.yaml` uses `ServerSideApply=true` and ignores `/spec/volumeName` on `PersistentVolumeClaim` resources so Kubernetes-assigned PV bindings are preserved during syncs.

### Inspecting Storage

```sh
kubectl get storageclass
kubectl get pv,pvc -A
talosctl --nodes 192.168.1.55 mounts | grep /var/mnt/storage
```

______________________________________________________________________

## Longhorn Distributed Storage

**[Longhorn](https://longhorn.io/)** (`kubernetes/workloads/longhorn-system/longhorn/`) provides replicated block storage across all three Talos nodes using `/var/mnt/storage/longhorn` (`siderolabs/iscsi-tools`, `siderolabs/util-linux-tools`, and `kubelet.extraMounts` for `/var/mnt/storage` configured in Talos):

- **StorageClass**: `longhorn` (`persistence.defaultClass: false`, `numberOfReplicas: "3"`, `replicaSoftAntiAffinity: false`).
- **Recurring Snapshots**: `RecurringJob` manifests in `kubernetes/workloads/longhorn-system/longhorn/recurringjobs.yaml` target the `default` group so volumes provisioned on `longhorn` automatically receive:
  - `snapshot-6h`: every 6 hours (`0 */6 * * *`), retaining 4 snapshots
  - `snapshot-daily`: daily at 03:00 UTC (`0 3 * * *`), retaining 7 snapshots
  - `snapshot-cleanup`: daily at 03:30 UTC (`30 3 * * *`) to purge expired snapshot chains

______________________________________________________________________

## Application transfers over NFS

The Ubuntu host at `192.168.1.3` can serve two exports to the Talos nodes. Use
`/media/nas` for writable transfers and `~/docker/homelab/appdata` for read-only access
to the legacy Docker data. Restore backups or cold filesystem copies into the destination
app's local storage. Keep running SQLite databases on local storage.

### Prepare the Ubuntu host

Run this as `juftin` on `192.168.1.3`. The setup checks that the RAID is mounted at
`/media/nas` and the legacy appdata directory exists. If the host already serves NFS,
check its current exports and NFSv4 root first.

```bash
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
  sudo exportfs -v
)
```

The export maps requests from the three Talos nodes to the `juftin` account, which also
writes archives directly on the Ubuntu host. Permit NFSv4 TCP port 2049 from those three
node addresses in the host firewall and keep the port private to the LAN.
See [Ubuntu's NFS guide](https://ubuntu.com/server/docs/service-nfs/) and
[export options](https://manpages.ubuntu.com/manpages/noble/man5/exports.5.html).

### Mount and transfer

With the default NFSv4 root and `juftin` home directory, the mount targets are
`192.168.1.3:/media/nas` and `192.168.1.3:/home/juftin/docker/homelab/appdata`.
If the server has a custom NFSv4 root, use paths relative to that root. Verify that the
NAS share can write a disposable file and that the appdata share is read-only. The
server's existing permissions determine which files `juftin` can read or write.
Store archives under `/media/nas/app-transfers/<app>/`. Stop the legacy app before
copying its filesystem directly from the appdata export.

### Transfer root-owned Docker volumes

The appdata export maps clients to `juftin`. Files readable only by root remain
unreadable over NFS. To capture them, stop the source container and archive its
data with `sudo` on the Ubuntu host. Run this as `juftin`, replacing `my-app` with
the appdata directory name. The archive stays readable by `juftin` over NFS and
records the files' original numeric ownership and permissions.

```bash
(
  set -eu
  umask 077
  app_name=my-app
  source_dir="$HOME/docker/homelab/appdata/$app_name"
  transfer_dir="/media/nas/app-transfers/$app_name"
  findmnt --mountpoint /media/nas >/dev/null
  mkdir -p -- "$transfer_dir"

  partial="$(mktemp "$transfer_dir/$app_name.XXXXXXXX.tar.partial")"
  trap 'rm -f -- "$partial"' EXIT
  sudo tar --create --file=- --numeric-owner --directory="$source_dir" . > "$partial"
  tar --list --file="$partial" >/dev/null
  archive="${partial%.partial}"
  mv -- "$partial" "$archive"
  printf '%s\n' "$archive"
)
```

For a filesystem restore, run GNU tar as UID 0 in the maintenance pod and extract
onto the destination app's empty local PVC using `--numeric-owner --same-owner --same-permissions`. Check that the destination app's runtime UID and GID match
the source before starting it. See [GNU tar's ownership and permissions options](https://www.gnu.org/software/tar/manual/html_node/Attributes.html).

### Migrate one app at a time

1. On the Docker host, inventory the app's actual mounts and runtime version. Check
   for named volumes, separately mounted files, symlink targets, and external databases.
   Map each persistent mount to its destination PVC or shared media path. Recreate
   credentials through the destination's secret backend and review its ingress independently.
2. Prepare the destination in GitOps with its PVC declared and its app containers stopped.
   Confirm any previously running pod has terminated. Use an empty PVC for the import and
   keep its definition across the import and startup revisions so Argo CD retains the claim.
3. Stop the legacy app before taking the final export. Use the app's native export and
   restore for settings or databases when available. For an external PostgreSQL database,
   pause application writes and use a database-native dump while the database is running.
   For plain directories or embedded databases, use the cold filesystem archive above.
4. For a filesystem import, copy the [one-time Job](examples/appdata-import-job.yaml)
   into the destination app's GitOps manifests. Set the `subPath`, archive filename,
   SHA-256 from `sha256sum` on the source host, and destination PVC name. Use a separate
   Job name for each PVC. If the NAS uses a custom NFSv4 root, adjust the NFS path to match.
   The Job reads the share through a read-only mount and verifies the checksum before
   extracting. It refuses a nonempty PVC and does not retry a failed extraction.
5. Check the Job's completion status and logs in the app namespace. If extraction stopped
   partway through, use a fresh empty claim for the retry and retain the failed claim until
   you can inspect it. After a successful import, remove the temporary Job from GitOps
   and start the destination in a new sync. Verify the app's sign-in, data, integrations,
   and access from its intended clients before retiring the old instance.
6. Keep the source volumes until you accept the cutover. If rolling back, stop the destination
   first. Account for any writes since cutover before restarting the source.

The Job mounts the target PVC in its own namespace. For app-native imports, follow the
app's restore procedure. Shared media can stay on the NAS as a separate mount. See
[Kubernetes volume types](https://kubernetes.io/docs/concepts/storage/volume-types/) and
[PostgreSQL backup and restore](https://www.postgresql.org/docs/current/backup.html).

## Snapshots & VolSync

Two data-protection controllers are installed in `kube-system`:

- **[snapshot-controller](https://github.com/kubernetes-csi/external-snapshotter)** (`kubernetes/workloads/kube-system/snapshot-controller/`): Installs CSI `VolumeSnapshot` CRDs and controller.
- **[VolSync](https://volsync.readthedocs.io/)** (`kubernetes/workloads/kube-system/volsync/`): Asynchronous PVC replication and backup operator (supporting Restic, Kopia, Rsync, and Rclone).

> [!NOTE]
> `VolSync` and `snapshot-controller` are deployed and ready, but per-app `ReplicationSource` / `ReplicationDestination` schedules are not yet configured for `node-local` PVCs. Because `local-path-provisioner` is not a CSI driver with native snapshots, VolSync backups against `node-local` PVCs should use `copyMethod: Direct` (or move the workload's PVC to `longhorn`, as done for `camply`).

Example `ReplicationSource` using Restic with `copyMethod: Direct`:

```yaml
apiVersion: volsync.backube/v1alpha1
kind: ReplicationSource
metadata:
  name: my-app-backup
  namespace: my-app
spec:
  sourcePVC: my-app-data
  trigger:
    schedule: 0 3 * * *
  restic:
    copyMethod: Direct
    repository: my-app-restic-secret
    retain:
      daily: 7
      weekly: 4
```

______________________________________________________________________

## Disaster Recovery

### etcd snapshots

An etcd snapshot captures the full control-plane state (including `Secret` contents) at a point in time and is the recovery point when quorum is lost or the API state is corrupted. It does **not** contain PVC data — that stays with the Longhorn tiers above. Treat snapshot files as secret-equivalent: they live in the gitignored `etcd-snapshots/` directory, are never committed, and should be copied off the operator host (for example to the NAS under the operator's own credentials).

- **Take one:** `task talos:etcd-snapshot` runs `talosctl etcd snapshot` against any healthy control-plane node (default `192.168.1.55`; override with `NODE_IP=…`), writes a timestamped `db-*.snapshot` to `SNAPSHOT_DIR` (default `<repo>/etcd-snapshots`), and prunes snapshots older than `RETENTION_DAYS` (default 14).

- **Schedule it on the operator host, not in-cluster:** `talosconfig` is cluster-admin-equivalent, so do not store it in a cluster `Secret` for a `CronJob`. A host cron entry such as the following is sufficient:

  ```cron
  0 4 * * * cd /path/to/home-ops && mise exec -- task talos:etcd-snapshot
  ```

- **Restore:** deploy the control-plane machines, confirm the `etcd` service is in `Preparing` state on the target node (`talosctl -n <IP> service etcd`), then run `talosctl -n <IP> bootstrap --recover-from=<snapshot-file>`. The remaining control planes join once the endpoint is up; regenerate `kubeconfig` (see step 2 below) and let ArgoCD reconcile forward from Git. If `etcd snapshot` itself fails because etcd is unhealthy, copy the raw database with `talosctl -n <IP> cp /var/lib/etcd/member/snap/db .` and add `--recover-skip-hash-check` to the bootstrap command.

- Restoring reverts API objects to snapshot time; Git/ArgoCD convergence and the Longhorn data tiers are unaffected. A full DR drill (`task bootstrap:talos` → `task bootstrap:apps`) is destructive and runs only in an explicitly approved maintenance window (HA plan Phase 4 gate) — it is not part of routine snapshots.

Because all cluster state is declared in Git and external secrets live in 1Password, recovery from a total node failure follows the standard bootstrap path:

1. **Prerequisites**: Ensure you have `age.key` (from 1Password) and a fresh checkout of `juftin/home-ops`.
2. **Restore Talos & Kubernetes**:
   - Boot the replacement hardware from the Talos Image Factory ISO (see [Talos & Node Provisioning](TALOS.md)).
   - Update disk IDs / MAC address in `talos/talconfig.yaml` if hardware changed.
   - Run `task bootstrap:talos` to apply configs, bootstrap etcd, and generate `kubeconfig`.
3. **Restore Core Platform & ArgoCD**:
   - Run `task bootstrap:apps` (see [Cluster Bootstrap](BOOTSTRAP.md)).
   - ArgoCD's `home-ops-root` automatically reconciles `kubernetes/argocd/` and all workloads under `kubernetes/workloads/` in sync-wave order.
4. **Restore Persistent Application Data**:
   - Application configs and secrets re-sync automatically from Git and 1Password.
   - Any stateful PVC data (PostgreSQL databases for `camply`, `lunchmoney`, `agentsview`; agent workspaces/homes; Loki/Prometheus history) must be restored from backups or re-initialized if not backed up off-node.
5. **Re-encrypt updated `kubeconfig`** (if cluster PKI changed):
   - Run `task encrypt` and commit updated `secrets/kubeconfig.enc.yaml`.

### Break-glass access (operator-local)

If the public ingress/auth path is down (e.g. Cloudflare Tunnel or Envoy outage) but the cluster itself is reachable from the LAN:

1. Port-forward to Authentik directly: `kubectl -n authentik port-forward svc/authentik-server 9000:9000`, then visit `http://localhost:9000/if/flow/default-authentication-flow/`.
2. Sign in with the bootstrap admin: password is `AUTHENTIK_BOOTSTRAP_PASSWORD` in the 1Password `authentik` item (synced into the `authentik-env` secret). This is the break-glass credential — rotate it after any use.
3. For database-level access, exec into a CNPG primary pod: `kubectl -n authentik exec authentik-cnpg-1 -c postgres -- psql -U postgres` (same in `camply` for `camply-cnpg-*`).

This is an operator-local recovery path only; it does not change the fail-closed posture for remote users, and protected apps still require Authentik authentication through their normal ingress routes.
