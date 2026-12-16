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

In Kubernetes, declare a static NFS PersistentVolume and a prebound claim in the
namespace of the maintenance pod. Use the appropriate export path above with
`nfsvers=4.1`, `hard`, and a `Retain` reclaim policy. For the legacy appdata export,
set `spec.nfs.readOnly: true` on the PersistentVolume. Mount the transfer claim alongside
the app's destination PVC in a temporary GitOps-managed pod. For a filesystem restore,
stop the app before the maintenance pod writes into its data directory. For a native
backup, mount the transfer claim read-only during import and use the app's restore tool.
See [Kubernetes PersistentVolumes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/).

## Snapshots & VolSync

Two data-protection controllers are installed in `kube-system`:

- **[snapshot-controller](https://github.com/kubernetes-csi/external-snapshotter)** (`kubernetes/workloads/kube-system/snapshot-controller/`): Installs CSI `VolumeSnapshot` CRDs and controller.
- **[VolSync](https://volsync.readthedocs.io/)** (`kubernetes/workloads/kube-system/volsync/`): Asynchronous PVC replication and backup operator (supporting Restic, Kopia, Rsync, and Rclone).

> [!NOTE]
> `VolSync` and `snapshot-controller` are deployed and ready, but per-app `ReplicationSource` / `ReplicationDestination` schedules are not yet configured for `node-local` PVCs. Because `local-path-provisioner` is not a CSI driver with native snapshots, VolSync backups against `node-local` PVCs should use `copyMethod: Direct` (or move to a CSI storage backend such as OpenEBS/Rook-Ceph when adding more nodes).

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
