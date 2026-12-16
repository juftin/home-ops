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

The Ubuntu host at `192.168.1.3` can serve a dedicated transfer directory from its RAID.
Store app backups or cold filesystem archives there, then restore each archive into the
destination app's local storage. Keep running SQLite databases on local storage.

### Prepare the Ubuntu host

Run this on `juftin@192.168.1.3`. Confirm `/media/storage` is the mounted RAID
before proceeding. If the host already serves NFS, check its current exports and NFSv4
root before adding this export.

```bash
(
  set -eu
  findmnt --mountpoint /media/storage
  sudo apt-get install nfs-kernel-server
  sudo install -d -m 0700 -o juftin -g "$(id -gn juftin)" /media/storage/app-transfers

  transfer_uid="$(id -u juftin)"
  transfer_gid="$(id -g juftin)"
  export_options="rw,sync,subtree_check,all_squash,anonuid=$transfer_uid,anongid=$transfer_gid,mountpoint=/media/storage"
  printf '/media/storage/app-transfers %s(%s) %s(%s) %s(%s)\n' \
    192.168.1.55 "$export_options" 192.168.1.179 "$export_options" \
    192.168.1.154 "$export_options" | sudo tee /etc/exports.d/app-transfers.exports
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

From a permitted Linux client with NFS tools, the mount target for an export with the
default NFSv4 root is `192.168.1.3:/media/storage/app-transfers`. If the server has a
custom NFSv4 root, use the path relative to that root. Verify the mount and test writing a
disposable file before transferring an archive. Use a subdirectory per application, such
as `homeassistant/`.

In Kubernetes, declare a static NFS PersistentVolume and a prebound claim in the
namespace of the maintenance pod. Use the server and export path above with
`nfsvers=4.1`, `hard`, and a `Retain` reclaim policy. Mount the transfer claim alongside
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
