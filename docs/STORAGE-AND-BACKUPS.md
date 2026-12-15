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
