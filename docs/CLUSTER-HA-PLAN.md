# Cluster HA & Redundancy Plan

> [!NOTE]
> **Status: planned, not executed.** Authored Git-only on 2026-12-18 against `main` at `53be156`.
> Execution starts at Phase 0 once cluster access is available. Writing this plan made no cluster
> changes.

## Purpose

The cluster is now three control-plane Talos nodes on 2.5 GbE. That provides etcd quorum and
enough bandwidth for replicated storage, but almost nothing above the control-plane layer is
redundant yet. This plan turns the three nodes into a cluster that survives the loss of one node
with bounded, observed behavior — one phase per PR, each verified on the live cluster, each with a
rollback path.

Phases are ordered by dependency, not by ambition. Nothing here requires new hardware; hardware
items are listed as optional in Phase 5.

______________________________________________________________________

## Baseline (verified on `main`)

| Area          | Current state                                                                                                                                                                                                    | Evidence                                                                                                                                                                    |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Nodes         | 3 × `controlPlane: true`, L2 VIP `192.168.1.145`, schedulable control planes, one 2.5 GbE NIC each, one `/var/mnt/storage` data disk each                                                                        | `talos/talconfig.yaml`, `talos/patches/controller/cluster.yaml`                                                                                                             |
| Storage       | `node-local` is the default class; ~20 PVCs node-pinned; no replication, no storage tiers                                                                                                                        | `kubernetes/workloads/kube-system/local-path-provisioner/values.yaml`, [Storage, Backups & DR](STORAGE-AND-BACKUPS.md)                                                      |
| Longhorn      | Chart files staged with `defaultReplicaCount: 3`, but `longhorn-system` is **not** in the ApplicationSet; `persistence.defaultClass: false`; Talos extensions and kubelet `extraMounts` absent                   | `kubernetes/workloads/longhorn-system/longhorn/values.yaml`, `kubernetes/argocd/applicationset.yaml`                                                                        |
| Backups       | `snapshot-controller` and `volsync` installed; no `ReplicationSource`, `ReplicationDestination`, `VolumeSnapshotClass`, or off-node backup target                                                                | [Storage, Backups & DR](STORAGE-AND-BACKUPS.md)                                                                                                                             |
| Scheduling    | Zero `PodDisruptionBudget`, `topologySpreadConstraints`, `priorityClass`, or HPA manifests; one `podAntiAffinity` (OpenClaw)                                                                                     | `kubernetes/workloads/`                                                                                                                                                     |
| Replicas      | Multi-replica: cloudflared (2), Envoy data-plane (2 per Gateway), Authentik server (2), CoreDNS (2), ESO webhook (2). Everything else is single                                                                  | `kubernetes/workloads/*/values.yaml`                                                                                                                                        |
| GitOps        | `argo-cd` chart bootstrapped with non-HA defaults; single `repo-server` runs the SOPS/CMP sidecar                                                                                                                | `bootstrap/helmfile.d/templates/values.yaml.gotmpl`                                                                                                                         |
| Observability | `kubeEtcd.enabled: false`; no etcd quorum alerts; Prometheus 30Gi and Loki 10Gi on `node-local`; Alertmanager ephemeral                                                                                          | `kubernetes/workloads/observability/kube-prometheus-stack/values.yaml`, [Observability](OBSERVABILITY.md)                                                                   |
| Ingress       | One Cloudflare Tunnel ID fronted by 2 connectors; wildcard → `envoy-external` → `HTTPRoute/authentik-protected` → `authentik-server`; single fail-closed auth upstream, single `node-local` Authentik PostgreSQL | `kubernetes/workloads/network/cloudflare-tunnel/values.yaml`, `kubernetes/workloads/auth/authentik/protected-httproute.yaml`, [Authentik migration](AUTHENTIK-MIGRATION.md) |
| Network       | Cilium L2 announcements only (no BGP/ClusterMesh), one elected announcer per LB IP, `spec.interfaces` commented out                                                                                              | `kubernetes/workloads/kube-system/cilium/networks.yaml`, [Networking & DNS](NETWORKING.md)                                                                                  |
| Docs          | Hardware tables say 1 node; LAN IP table missing `.149`, `.154`, `.179`; `ARCHITECTURE.md` / `APP-ACCESS.md` still describe 8 explicit Pomerium tunnel rules                                                     | `README.md`, `docs/index.md`, `docs/NETWORKING.md`, `docs/ARCHITECTURE.md`                                                                                                  |

______________________________________________________________________

## Goals and acceptance criteria

1. **G1 — Survive one node loss.** Stateless infrastructure keeps serving; stateful apps restart
   on a surviving node with no manual volume intervention.
2. **G2 — No single-node data loss.** Every stateful PVC is either on the 3-replica `longhorn`
   class or on `longhorn-backup` with a scheduled off-node backup and a tested restore; documented
   RPO/RTO for the latter.
3. **G3 — Safe disruptions.** PDBs, topology spread, and priority classes cover multi-replica
   infrastructure; a node drain or `task talos:upgrade-node` cannot take out DNS, ingress, auth,
   and GitOps simultaneously.
4. **G4 — Observable control plane.** etcd member/quorum health is scraped and alerted; Longhorn
   degraded volumes and replica rebuilds are alerted.
5. **G5 — Redundant GitOps and reconcilers.** ArgoCD runs in HA mode with the SOPS/CMP render path
   working on every `repo-server` replica.
6. **G6 — Proven recovery.** An etcd snapshot, a PVC restore, and a one-node drain drill have all
   been executed successfully and documented.

### Non-goals

- Active-active replicas for SQLite / single-writer apps (ntfy, T3 Code, OpenClaw, Herdr, Rex,
  Home Assistant, Radar, Loki SingleBinary). Replicated storage gives them rescheduling, not
  multiple writers. Never scale these past one replica.
- Rook-Ceph / OpenEBS (Longhorn is already chosen and 3 nodes with 2.5 GbE is the right size).
- Five control planes, dedicated worker nodes, multi-cluster, ClusterMesh, or BGP unless the LAN
  router turns out to support it.
- Replacing the intentional single-replica 1Password Connect decision in
  `specs/001-external-secrets-1password/research.md` without a separate spec change.

______________________________________________________________________

## Storage tiers

Three classes, chosen per workload. The third tier pays for scheduled backups instead of 3×
replication on data that is large, cold, or reconstructible.

| Class             | Backing                                           | Live replicas            | Backup                              | Use for                                                                                                                            |
| ----------------- | ------------------------------------------------- | ------------------------ | ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| `node-local`      | `local-path-provisioner` (host path, node-pinned) | 1                        | None                                | Scratch, caches, ephemeral data                                                                                                    |
| `longhorn`        | Longhorn CSI                                      | 3 (strict anti-affinity) | `RecurringJob` snapshots (Phase 1)  | Live state that must survive a node loss with no restore step: Authentik, Camply, Lunch Money, and AgentsView databases; app homes |
| `longhorn-backup` | Longhorn CSI                                      | 1                        | Scheduled off-node backup (Phase 3) | Cold or bulk data: agent workspaces, Home Assistant config/history, Loki/Prometheus history, archives, media                       |

`longhorn-backup` is a `StorageClass` with `provisioner: driver.longhorn.io`,
`numberOfReplicas: "1"`, and `recurringJobSelector` referencing a dedicated `RecurringJob` group
(e.g. `backup-only`) whose jobs use `task: backup` against the backup target. Use a dedicated
group, **not** the `default` group from PR #354: Longhorn applies default-group jobs to any volume
with no job labels, which would silently give the 3-replica class full backup uploads on top of its
snapshot schedule.

**Decision (D1): Longhorn-native backups, not VolSync, for both Longhorn classes.**
`recurringJobSelector` on the StorageClass self-enforces the schedule — any future volume
provisioned with the class gets those jobs, with no per-PVC `ReplicationSource` manifest or
coverage audit. Configure the target once through the chart's `defaultBackupStore.backupTarget` and
`defaultBackupStore.backupTargetCredentialSecret`; the credential secret lives in
`longhorn-system` and comes from 1Password via `ExternalSecret`. Longhorn backup jobs are
incremental block-level snapshots and restore straight into a Longhorn volume, so replication and
backup share one operator, one credential set, and one restore procedure.

VolSync stays deployed for what it is actually good at: `copyMethod: Direct` backups of any PVCs
that remain on `node-local`, and future cross-cluster replication. **Never run both mechanisms
against the same PVC** — that gives two RPOs, two credential sets, two restore procedures, and
double the backup traffic for no extra durability.

**Job-group gotcha:** the `default` group applies to volumes with no job labels. PR #354's snapshot
jobs use `default`, so the `longhorn` class (no selector) gets them for free, while
`longhorn-backup` volumes carry explicit labels and do not. If we later add a backup job group to
the `longhorn` class for off-node copies, that selector must also list the snapshot jobs
explicitly, or those snapshots silently stop running.

**Tradeoffs to record when assigning a workload to `longhorn-backup`:** no live redundancy, so RPO
equals the backup interval and RTO equals restore plus pod restart; a lost node or disk means
restoring from the last backup, not instant failover. In exchange it uses one third of the capacity
and avoids continuous replica traffic on the shared 2.5 GbE link. Volumes remain `ReadWriteOnce`
and single-writer. Backup credentials come from 1Password via `ExternalSecret`, never plaintext.
**D1 and D2 are settled** (Longhorn-native backups to the NAS), so this tier must not carry
workload data before Phase 3 lands.

______________________________________________________________________

## Failover behavior

The [acceptance matrix](#acceptance-matrix) states expected outcomes; this section states **what is
automatic, what is manual, and the sequence** for each storage tier. Nothing here is automatic until
the phases that install the mechanisms land: Longhorn in Phase 1, PDBs/spread/ArgoCD HA in Phase 2,
and CNPG in Phase 4.

### Per-tier failover matrix

| Tier                          | Node loss                                                                                                                                                                                                                                                                                                            | Disk / replica loss                                                                                                                                                                                                                                                         | App crash                                                                                                     | Automatic?                                                                                         | RPO / RTO                                                        |
| ----------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------- |
| `longhorn` (3 replicas)       | Kubernetes marks the node `NotReady` after ~1 min and pods `Unknown`/`NodeLost` after ~5 min; Longhorn's `nodeDownPodDeletionPolicy: delete-both-statefulset-and-deployment-pod` force-deletes terminating pods, Kubernetes detaches the volume, and replacement pods start on a surviving node with 2 of 3 replicas | Volume stays degraded (2/3); with `replicaSoftAntiAffinity: false` there is no third node to rebuild onto, so recovery waits for the node/disk to return, then reuses the failed replica (up to `replica-replenishment-wait-interval`, default 600s) or does a full rebuild | Controller restarts the pod; unexpected detach also triggers automatic workload-pod deletion and reattachment | **Yes**, but with a detection/eviction delay plus pod startup, and a degraded-but-available volume | RPO 0; RTO ≈ detection (~5 min) + pod start — measure in Phase 6 |
| `longhorn-backup` (1 replica) | Transient outage: pod reattaches when the node returns. Permanent node/disk loss: no healthy replica, volume unusable, data is restored from the last off-node backup                                                                                                                                                | Same — backup is the only copy                                                                                                                                                                                                                                              | Pod restarts only when its node/volume is back                                                                | **No** on permanent loss: manual restore                                                           | RPO = backup interval; RTO = restore + new claim + app repoint   |
| `node-local`                  | Pod stays `Pending`, pinned by PV node affinity; cannot reschedule                                                                                                                                                                                                                                                   | Data gone with the disk                                                                                                                                                                                                                                                     | Restarts on the same node only                                                                                | **No**                                                                                             | n/a — Phase 3 migrates all stateful claims away                  |

**Why `longhorn` needs that setting**: with a `ReadWriteOnce` volume, Kubernetes will not force-delete a
StatefulSet pod (stable identity) and a new Deployment pod gets stuck in `ContainerCreating` because
the old volume is still attached to the lost node. The repo's
`nodeDownPodDeletionPolicy: delete-both-statefulset-and-deployment-pod` is what turns this into
automatic failover. Verify it is actually applied in Phase 1 — if it is missing, node-loss recovery
is manual.

**Restoring `longhorn-backup`** (manual, GitOps): a Longhorn restore creates a new volume, either via
a StorageClass `fromBackup` parameter or a `Volume` CR plus a manually bound PV/PVC (the PV
`volumeHandle` must match the Volume CR name). Because `storageClassName` and PV bindings are
immutable, the app needs a **new claim name** and its `existingClaim` repointed in Git; keep the old
claim under the existing retention annotations until the restore is accepted. Retrieve the backup URL
with `kubectl get backup.longhorn.io <name> -n longhorn-system -o jsonpath='{.status.url}'`, verify
checksums/data parity, and record the observed RPO/RTO. Restores read from the NAS over the same
shared 2.5 GbE link, so schedule them off-peak too.

### Platform failover outside storage

| Component                                                      | Automatic?                | Notes                                                                                                                              |
| -------------------------------------------------------------- | ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| etcd quorum (3 control planes)                                 | Yes                       | Tolerates 1 node loss (2/3); 2-node loss is out of scope for this 3-node design                                                    |
| Talos L2 API VIP                                               | Yes                       | Leader election, single owner; Cilium uses `k8sServiceHost: 127.0.0.1:7445`, so CNI does not depend on the VIP                     |
| Cilium L2 announcements                                        | Yes                       | One elected announcer per LB IP with a convergence gap; `spec.interfaces` is still commented out                                   |
| CoreDNS, cloudflared, Envoy, Authentik, ESO (2 replicas today) | Partially                 | No PDBs, topology spread, or priority classes until Phase 2; replicas can co-locate on one node today                              |
| ArgoCD `repo-server` / Redis / server                          | Not until Phase 2         | Chart defaults are non-HA                                                                                                          |
| PostgreSQL (Authentik, Camply, Lunch Money, AgentsView)        | Pod restart, not failover | Automatic restart on a healthy `longhorn` volume; **DB-level automatic failover only for Authentik and Camply after Phase 4 CNPG** |
| SQLite / single-writer apps                                    | Reschedule only           | One replica by design; no active-active                                                                                            |

### Node-loss runbook

1. **Detect**: node/`NotReady` and etcd alerts, Longhorn degraded-volume/rebuild/failed-backup alerts,
   then `kubectl get nodes -o wide` and `kubectl -n longhorn-system get volumes,replicas,engines`.
2. **Let automatic failover run and time it**: ~1 min to `NotReady`, ~5 min to
   `Unknown`/`NodeLost`, then Longhorn force-deletes terminating pods and Kubernetes starts
   replacements. Record the observed RTO.
3. **Verify**: `kubectl get pods -A -o wide`, `kubectl get pdb -A` (after Phase 2),
   `kubectl get applications -n argocd`, `kubectl get gateway,httproute -A`, then smoke-test public
   sites, admin SSO, and Tailscale routes.
4. **For `longhorn-backup` claims only**: if the node/disk is permanently lost, execute the manual
   restore described above, repoint the app's `existingClaim` in a GitOps PR, and verify data parity
   and checksums.
5. **When the node returns**: check whether Longhorn reuses the failed replica (delta) or performs a
   full rebuild, watch the shared 2.5 GbE link, and confirm etcd latency stays within the Phase 0
   baseline (acceptance matrix).
6. **Record** which steps were automatic and which needed intervention in the phase PR. Any manual
   step outside the expected backup-tier restore is a gap to fix (PDB, allowlist, rebuild tuning,
   or alerting) before sign-off.

**Not covered by automatic failover**: site/correlated failure (power/switch) — the NAS shares the
failure domain until Phase 5 item 6 decides on off-site; two-node loss (etcd quorum); backup-tier
restores; off-site copies; break-glass access; and any ingress/auth path change, which requires
manifest updates to `CiliumNetworkPolicy` allowlists and tunnel rules.

______________________________________________________________________

## Access prerequisites

| Capability                                             | How to obtain                            | Needed from |
| ------------------------------------------------------ | ---------------------------------------- | ----------- |
| `age.key`                                              | Restore from 1Password to the repo root  | Phase 0     |
| `kubeconfig`                                           | `task decrypt` (needs `age.key`)         | Phase 0     |
| `talos/clusterconfig/talosconfig`                      | `task talos:generate-config`             | Phase 0     |
| Pinned tools and hooks                                 | `mise install`, `pre-commit install`     | Phase 0     |
| 1Password vault, Cloudflare, Google admin              | Operator credentials (human-in-the-loop) | Phases 3–5  |
| Ubuntu NAS `192.168.1.3:/media/nas` or an S3/R2 bucket | Backup target for Phase 3                | Phase 3     |
| Console / physical access to the three nodes           | Talos config apply, upgrades, UPS work   | Phases 1, 5 |

The worktree used for feature work must symlink `age.key` and `kubeconfig` via
`task dev:worktree:create` — worktrees do not share gitignored files.

______________________________________________________________________

## Invariants (every phase)

- **GitOps only.** Never `kubectl apply` to test changes; ArgoCD reconciles drift from Git.
- **One worktree per phase, one PR per self-contained change** (Phases 3–5 intentionally use
  several PRs): `task dev:worktree:create NAME=home-ops-ha-<phase>`.
- **Always** `task lint` then `task dev:validate` before committing; replicate CI with
  `task dev:validate:ci`. `task lint` auto-fixes formatting — run until clean.
- Branch testing uses `task dev:start` / `task dev:sync`; **always** finish with `task dev:stop`,
  even on failure, so reconciliation returns to `main`.
- **No plaintext secrets.** New `*.sops.yaml` must be SOPS-encrypted; prefer `ExternalSecret` +
  1Password (including backup repository credentials). Never commit decrypted secrets.
- **Persistent device IDs** for Talos `installDisk` and `machineDisks[].device`.
- PVC migrations keep the old claims (`helm.sh/resource-policy: keep`, `Prune=false`) until the
  cutover is accepted. `storageClassName` is immutable, so migration means new claim names.
- Verify `Application` `Synced` / `Healthy` and wait for a full reconciliation before the next
  phase. Check the [Post-Merge Verification](POST-MERGE-VERIFICATION.md) checklist.
- Each phase records its rollback before merging.

______________________________________________________________________

## Roadmap at a glance

| Phase | Title                                            | Source / PR                                                                     | Cluster access           |
| ----- | ------------------------------------------------ | ------------------------------------------------------------------------------- | ------------------------ |
| 0     | Access & baseline                                | New docs/PR as needed                                                           | Read-only cluster        |
| 1     | Finish the Longhorn rollout                      | Rebase [PR #354](https://github.com/juftin/home-ops/pull/354)                   | Full, incl. Talos        |
| 2     | Scheduling safety net, ArgoCD HA, etcd alerts    | New PR (optionally with [PR #288](https://github.com/juftin/home-ops/pull/288)) | Full                     |
| 3     | Storage tiers, generalization & off-node backups | One PR per app group                                                            | Full, 1Password/NAS      |
| 4     | Control-plane DR, auth path, image mirror        | Several PRs                                                                     | Full, maintenance window |
| 5     | Observability HA & edge redundancy               | Several PRs                                                                     | Full, physical access    |
| 6     | Validation & sign-off                            | Docs PR                                                                         | Full                     |

______________________________________________________________________

## Cluster inspection & per-application decisions

This plan was authored Git-only. The executing agent must replace every assumption here with
observed cluster state in Phase 0, then use that evidence to make a recorded decision for **each
application**. No app changes storage class, replica count, backup schedule, or routing until its
decision row below is filled in the corresponding phase PR.

### Inspection checklist (read-only, Phase 0)

```bash
# Nodes, disks, NICs, control plane
kubectl get nodes -o wide
talosctl --nodes <IP> health
talosctl --nodes <IP> get members
talosctl --nodes <IP> etcd members
talosctl --nodes <IP> mounts | grep /var/mnt/storage
talosctl --nodes <IP> get disks
talosctl --nodes <IP> get links          # negotiated speed, MAC, MTU

# GitOps and control plane
kubectl get applications,appprojects -n argocd
kubectl -n argocd get deploy,statefulset,pods
kubectl get pods -n longhorn-system
kubectl get storageclass,volumesnapshotclass

# Storage and data
kubectl get pvc,pv -A
kubectl get pv -A -o yaml                # nodeAffinity: which node each node-local PV is pinned to
kubectl -n longhorn-system get volumes,replicas,recurringjobs,backuptargets,engines
kubectl -A get replicationsources,replicationdestinations,volumesnapshots

# Workloads and scheduling
kubectl -A get deploy,statefulset,daemonset -o wide
kubectl get pdb -A
kubectl describe deploy <name> -n <ns>   # affinity, spread, priorityClass, probes, resources
kubectl -A get configmap,secret          # names only — never print secret values

# Networking, ingress, DNS
kubectl get ciliumloadbalancerippool,ciliuml2announcementpolicy
kubectl -A get gateway,httproute,ingress,svc
kubectl get ciliumnetworkpolicy,networkpolicy -A
kubectl -A get externalsecret,clustersecretstore,clusterexternalsecret

# Observability
kubectl -A get servicemonitor,podmonitor,prometheusrule
kubectl -A get events --field-selector type=Warning
```

```bash
# Performance and backup-path baselines (see Phase 0 steps 5-6)
iperf3 -s / iperf3 -c <peer-node-ip>                  # node-to-node 2.5 GbE
iperf3 -c 192.168.1.3                                # backup path to the NAS
fio --name=baseline --rw=randrw --bs=4k --ioengine=libaio --iodepth=16 --size=1G
# plus: DNS lookup latency, image pull time, etcd peer/fsync latency baseline
```

Longhorn CRDs are `longhorn.io/v1beta2`; adjust resource names if the installed chart version
differs. Use `kubectl describe`/`get -o yaml` rather than printing secret data. Never use
`kubectl apply` to test anything — ArgoCD is the source of truth.

**Radar MCP** (read-only, via `kubectl --kubeconfig kubeconfig port-forward -n radar svc/radar 9280:9280`): `get_cluster_overview` + `issues`, then `diagnose` for any failing workload,
`get_rightsizing` (`{"scope": "cluster"}`) + `top_resources`, `get_cluster_audit` (`severity: high`), `get_prometheus_rules` (`state: firing`), and `get_events` (`type: Warning`). Do not use
Radar's write tools.

### Questions the inspection must answer

1. Is Longhorn actually reconciled — `Application` healthy, `longhorn` StorageClass present, 3
   healthy replicas per volume, managers on all nodes, and any backup target configured?
2. Do all three nodes have the `iscsi-tools`/`util-linux-tools` extensions and kubelet
   `extraMounts`? Are etcd members/quorum healthy, and is the 2.5 GbE link negotiated at full
   speed on each NIC? What are the NIC names for `spec.interfaces` and the NAS NIC speed?
3. What is the actual PVC usage versus declared size? Which claims are genuinely stateful versus
   scratch, which node is each `node-local` PV pinned to, and are any claims `Pending` or unbound?
4. Which workloads have PDBs, topology spread, priority classes, probes, and resource
   requests/limits? Which are `Recreate` singletons? What is the etcd latency baseline, which node
   announces each LB IP, and which LAN IPs are free (including `.149`, `.154`, `.179`)?
5. What is the live ingress/auth path — is the Authentik cutover complete, is Pomerium still
   serving `oauth`, what do the `CiliumNetworkPolicy` allowlists permit, and which Tailscale
   routes exist? What is the ArgoCD HA state, are SOPS/CMP sidecars on every `repo-server`, and
   are ExternalSecrets synced?
6. Is the NAS reachable and writable from all three node IPs at the measured speed, and when is
   an off-peak backup window actually quiet on this cluster?

### Current application state (verified on `main`)

| App / namespace                                                | Persistent state (current)                                   | Shape / access                                                                       | Plan default                                                    |
| -------------------------------------------------------------- | ------------------------------------------------------------ | ------------------------------------------------------------------------------------ | --------------------------------------------------------------- |
| `agentsview`                                                   | 1Gi app + 10Gi PostgreSQL, `node-local`                      | 1 replica; admin SSO                                                                 | DB → `longhorn`; Longhorn-only under D3                         |
| `camply`                                                       | 10Gi PostgreSQL, 2Gi Valkey, 5Gi Prometheus, `node-local`    | Chart defaults; public `camply.rocks`                                                | Phase 1 / #354 → `longhorn`; D3 CNPG second                     |
| `camply-dev`                                                   | 5Gi PostgreSQL, 1Gi Valkey, 2Gi Prometheus, `node-local`     | Dev stack; `camply.juftin.dev` via `envoy-external`                                  | → `longhorn`; dev-specific RPO                                  |
| `echo`                                                         | None                                                         | 1 replica, `RollingUpdate`; test app                                                 | Stateless → scale + PDB                                         |
| `herdr`                                                        | 5Gi home, 20Gi workspace, 2Gi agentsview-data, `node-local`  | 1 replica `Recreate`; admin SSO                                                      | Workspace → `longhorn-backup` (D8); home → `longhorn`           |
| `homeassistant`                                                | 20Gi config, `node-local`                                    | 1 replica `Recreate`; Tailscale + Cilium restriction                                 | → `longhorn` (D8 minimal)                                       |
| `agent-tools`                                                  | ConfigMaps only                                              | Shared installer, stateless                                                          | No state decision                                               |
| `lunchmoney`                                                   | 5Gi PostgreSQL, 1Gi Valkey, `node-local`                     | 4 × 1 replica; LAN + Tailscale                                                       | DB → `longhorn`; Longhorn-only under D3                         |
| `ntfy`                                                         | 5Gi SQLite cache, `node-local`                               | 1 replica `Recreate`; public subscriptions                                           | → `longhorn` (D8 minimal)                                       |
| `openclaw`                                                     | 10Gi home, 2Gi agentsview-data, `node-local`                 | 1 replica `Recreate`; only repo `podAntiAffinity`; admin SSO                         | → `longhorn`                                                    |
| `radar`                                                        | 1Gi SQLite timeline, `node-local`                            | 1 replica; admin SSO + MCP                                                           | → `longhorn` (D8 minimal)                                       |
| `rex`                                                          | 10Gi home, `node-local`                                      | 1 replica `Recreate`; embedded Tailscale                                             | → `longhorn`                                                    |
| `t3code`                                                       | 10Gi home, 20Gi workspace, 2Gi agentsview-data, `node-local` | 1 replica `Recreate`; admin SSO + Tailscale                                          | Workspace → `longhorn-backup` (D8); home → `longhorn`           |
| `workspace`                                                    | None (Muximux)                                               | Admin SSO; proxies other app Services                                                | Stateless → scale + PDB                                         |
| `auth/authentik`                                               | 8Gi PostgreSQL (implicit default `node-local`)               | Server 2 replicas; embedded proxy is the single fail-closed upstream for 8 hostnames | D3 → CNPG first; → `longhorn`                                   |
| `network/pomerium`                                             | 1Gi `pomerium-data`, `node-local`                            | 1 replica `Recreate`; LB `.149`; legacy auth path                                    | Retirement branch (Phase 4), retain PVC through rollback window |
| `network/cloudflare-tunnel`                                    | ConfigMap rules only                                         | 2 connectors, one tunnel ID                                                          | Stateless → PDB/spread                                          |
| `network/cloudflare-dns`                                       | None                                                         | `external-dns`, 1 replica                                                            | Stateless → scale + PDB                                         |
| `network/k8s-gateway`                                          | None                                                         | LAN DNS `.146`, 1 replica                                                            | Stateless → scale + second resolver IP (Phase 5)                |
| `network/envoy-gateway`                                        | None                                                         | Controller 1 replica; Envoy data plane 2                                             | Stateless → PDB/spread; optional outlier detection              |
| `network/error-pages`                                          | None                                                         | Static 404 app                                                                       | Stateless                                                       |
| `cert-manager/cert-manager`                                    | None                                                         | 1 replica                                                                            | Stateless → scale + PDB                                         |
| `external-secrets/onepassword`                                 | `emptyDir` cache                                             | Connect 1 replica (spec decision D7)                                                 | Keep single                                                     |
| `external-secrets/external-secrets`                            | None                                                         | Controller 1 (`leaderElect`), webhook 2                                              | Stateless → scale + PDB                                         |
| `kube-system/cilium`                                           | None                                                         | Agent DaemonSet, operator 1                                                          | Operator → scale + PDB                                          |
| `kube-system/coredns`                                          | None                                                         | 2 replicas, no PDB/anti-affinity                                                     | PDB + spread + priority                                         |
| `kube-system/local-path-provisioner`                           | Host path `/var/mnt/storage`                                 | Default class `node-local`                                                           | Keep for scratch only                                           |
| `kube-system/reloader`                                         | None                                                         | 1 replica                                                                            | Stateless; optional annotation scoping                          |
| `kube-system/snapshot-controller`, `volsync`, `metrics-server` | None                                                         | Controllers                                                                          | Keep; VSC added in Phase 2                                      |
| `longhorn-system/longhorn`                                     | `/var/mnt/storage/longhorn`                                  | UI 1 replica; not in ApplicationSet                                                  | Phase 1 wiring; UI → scale                                      |
| `observability/kube-prometheus-stack`                          | 30Gi Prometheus, `node-local`; Alertmanager ephemeral        | 1 Prometheus; scrape everything                                                      | Prometheus 30Gi → `longhorn-backup` (D8); HA in Phase 5         |
| `observability/loki`                                           | 10Gi, `node-local`                                           | `SingleBinary`, `replication_factor: 1`                                              | → `longhorn-backup` (D8); Phase 5 HA                            |
| `observability/alloy`                                          | None                                                         | DaemonSet                                                                            | No state decision                                               |
| `tailscale/tailscale`                                          | None                                                         | Operator + userspace proxies                                                         | Stateless; private ingress paths                                |

### Per-application decision record (fill one row per app)

| App     | Tier                                                  | Replicas & PDB                        | Backup schedule / RPO / RTO                | Ingress & policy changes                        | Evidence & sign-off                  |
| ------- | ----------------------------------------------------- | ------------------------------------- | ------------------------------------------ | ----------------------------------------------- | ------------------------------------ |
| `<app>` | `longhorn` / `longhorn-backup` / `node-local` scratch | Replica count, `minAvailable`, spread | Cron, retention, measured RPO/RTO or `n/a` | Route, tunnel rule, `CiliumNetworkPolicy`, auth | Phase 0 inspection result + approval |

**Handoff artifact**: create `docs/CLUSTER-HA-DECISIONS.md` in the Phase 0 PR as the single source of
truth. Put the inspection results (or a summary with paths to the captured outputs) and the full
decision-record table there, then update it in each phase PR as apps are classified and changed.
Phase PR bodies link to that file; decisions must not be scattered across PR descriptions. Nothing
in that file changes cluster state.

Apply these rules uniformly when filling rows:

- **Stateless infrastructure** → 2–3 replicas, `minAvailable: 1` PDB, topology spread on
  `kubernetes.io/hostname`, and a system priority class. Never set `minAvailable` equal to the
  replica count.
- **Databases and live state** → `longhorn` (3 replicas, snapshots); CNPG only under D3
  (Authentik first, then Camply). Everything else stays Longhorn-only.
- **Cold/bulk data** → `longhorn-backup` (1 replica, off-peak scheduled backup), limited to the D8
  minimal set. Record RPO/RTO before moving any additional workload onto this tier.
- **SQLite / single-writer apps** → exactly one replica with `Recreate`; replicated storage gives
  reattachment, not active-active.
- **Any new ingress path** → update the relevant `CiliumNetworkPolicy` allowlists and keep explicit
  `cloudflare-tunnel` rules before the wildcard rule.
- **Secrets** → `ExternalSecret` + 1Password; no plaintext, no printed secret values.
- **Per-app acceptance** → `Application` Synced/Healthy, pods Ready, probes pass, routes work,
  data parity verified, and a restore drill where the tier requires one.

______________________________________________________________________

## Phase 0 — Access & baseline

**Objective:** establish credentials and a factual baseline before any change.

1. Place `age.key` at the repo root, run `task decrypt` for `kubeconfig`, and
   `task talos:generate-config` for `talosconfig`. Install tools with `mise install` and
   `pre-commit install`.
2. Capture a read-only baseline: `kubectl get nodes -o wide`, `kubectl get pdb -A`,
   `kubectl get pvc,pv -A`, `kubectl get storageclass`, `kubectl get applications -n argocd`,
   `talosctl --nodes <IP> health`, `talosctl --nodes <IP> etcd members`, and the state of the
   `longhorn-system` namespace.
3. Take a manual `talosctl etcd snapshot` to the NAS as the pre-change recovery point. Confirm
   `age.key` and `talos/talsecret.sops.yaml` recovery from 1Password is possible, and that
   `192.168.1.3:/media/nas` is reachable from all three node IPs.
4. Open the docs-only PR that fixes the stale hardware tables (`README.md`, `docs/index.md`), the
   LAN IP table (`.149`, `.154`, `.179`), `talos/clusterconfig/.gitignore`, and the obsolete
   explicit-Pomerium-tunnel-rule descriptions in `docs/ARCHITECTURE.md` / `docs/APP-ACCESS.md`.
5. Record performance baselines for later comparison: `iperf3` node-to-node on the 2.5 GbE link,
   `fio` on `node-local` (and later on both Longhorn classes), image pull time, and DNS lookup
   latency. Every optional optimization in [Optional backlog](#optional-backlog-performance-efficiency--failover-extras)
   needs a before/after number.
6. Measure the **backup path** before choosing any backup cadence: `iperf3` from each Talos node (or
   a pod) to `192.168.1.3`, plus the NAS NIC speed and NFS export options on the Ubuntu host. A
   1 GbE NAS caps backups near ~110 MB/s, and the docs' `sync` export adds fsync latency; both
   share the same LAN and switch as Longhorn replication and etcd peer traffic.
7. Run the full [Cluster inspection & per-application decisions](#cluster-inspection--per-application-decisions)
   checklist and attach the results to the Phase 0 PR. Every later decision is made against this
   recorded evidence, not against assumptions in this plan.

**Verify:** `task dev:validate` passes with the restored `age.key` (full decryption and rendering),
plus `task dev:validate:ci`; the cluster, performance, and backup-path baselines and the inspection
results are recorded in `docs/CLUSTER-HA-DECISIONS.md`; the etcd snapshot file exists and is readable
on the NAS.

**Rollback:** none — read-only plus docs.

______________________________________________________________________

## Phase 1 — Finish the Longhorn rollout

**Objective:** make [PR #354](https://github.com/juftin/home-ops/pull/354) mergeable and land the
replicated storage substrate. This PR is effectively "finish the Longhorn rollout", not just a
Camply migration: `longhorn-system` is currently outside ArgoCD discovery.

1. Rebase `replicate-camply-pvc` onto current `main` and resolve conflicts in `README.md`,
   `docs/STORAGE-AND-BACKUPS.md`, `talos/talconfig.yaml`, and
   `kubernetes/workloads/longhorn-system/longhorn/values.yaml`. Keep its test plan intact.
2. **Talos prerequisites first.** Switch all three nodes to the schematic with
   `siderolabs/iscsi-tools` and `siderolabs/util-linux-tools`, and add the kubelet
   `extraMounts` bind mount for `/var/mnt/storage` (`bind, rshared, rw`). Apply one node at a
   time with `task talos:apply-node IP=192.168.1.55`, `.179`, `.154`, verifying each node is
   healthy and rejoined etcd before moving on. Do not run `task bootstrap:talos` on an existing
   cluster.
3. Land the ArgoCD wiring: `folder: longhorn-system` at wave `0`, the dedicated
   `appproject-longhorn-system.yaml`, `preUpgradeChecker.jobEnabled: false`, and the
   `RecurringJob` snapshot schedules (`snapshot-6h`, `snapshot-daily`, `snapshot-cleanup`).
4. Verify Longhorn itself before any PVC changes: `Application` healthy, `longhorn` StorageClass
   present, three healthy replicas per volume, managers and UI running on all nodes.
5. Migrate Camply's three claims following `docs/CAMPLY-SETUP.md`: pre-provision the `-longhorn`
   claims, pause writes, dump PostgreSQL, copy the Valkey/Prometheus data, verify, re-enable sync.
   Do not delete the original `node-local` claims during the rollback window.

**Verify:** Talos extensions and `extraMounts` present on each node;
`kubectl get pods -n longhorn-system`; three healthy Longhorn replicas; `RecurringJob` snapshots
appearing on schedule; Camply frontend/API/workers healthy with data parity;
`task dev:validate` clean.

**Rollback:** revert the Camply claim switch (old claims are retained), keep Longhorn installed;
revert the ArgoCD wiring only if Longhorn itself is unhealthy; revert the Talos schematic last and
one node at a time.

**Gate:** full cluster + Talos access; possible console access for node config applies.

______________________________________________________________________

## Phase 2 — Scheduling safety net, ArgoCD HA, etcd alerts

**Objective:** make upgrades and node loss non-events for infrastructure, and make the control
plane observable and self-healing.

1. Add `PodDisruptionBudget` (`minAvailable: 1` for 2-replica components),
   `topologySpreadConstraints` on `kubernetes.io/hostname` (`ScheduleAnyway` to avoid unschedulable
   pods), pod anti-affinity, and `system-cluster-critical` priority classes for CoreDNS,
   cloudflared, Envoy, ESO, Authentik, and ArgoCD. Do not set `minAvailable` equal to the replica
   count.
2. Scale stateless infrastructure to 2–3 replicas: `cert-manager` controller, Cilium operator,
   `external-dns`, `k8s-gateway`, the Envoy Gateway controller, Tailscale operator, ESO
   controller, Reloader, Hubble relay, and Longhorn UI. Leave stateful singletons alone.
3. ArgoCD HA on top of [PR #288](https://github.com/juftin/home-ops/pull/288) (chart 10.x):
   `redis-ha.enabled: true`, `server`/`repoServer` autoscaling with `minReplicas: 2`,
   `applicationSet.replicas: 2`, `controller.replicas: 1` (sharding is out of scope). The chart
   requires at least three nodes for Redis anti-affinity, which fits because control planes are
   schedulable — re-verify this assumption if control planes are ever tainted. Confirm the SOPS
   init container, `sops-age` secret, and CMP sidecar work on **every** `repo-server` replica by
   rendering a SOPS-bearing app.
4. Add an etcd metrics scrape (custom `ServiceMonitor` for the Talos etcd metrics endpoint or
   `kubeEtcd` configuration) plus a `PrometheusRule` for member-down / no-leader / quorum loss,
   and rules for Longhorn degraded volumes, replica rebuilds, and failed backups. `kubeEtcd` is
   currently disabled and [Observability](OBSERVABILITY.md) documents that Talos etcd metrics are
   not exposed by default, so validate the scrape targets explicitly.
5. Add a `VolumeSnapshotClass` for Longhorn (needed by the D3 CNPG `volumeSnapshot` backups, and
   by VolSync `copyMethod: Snapshot` if it is ever used) and uncomment `spec.interfaces` in
   `kubernetes/workloads/kube-system/cilium/networks.yaml` so L2 announcements stay on the 2.5 GbE
   NIC.

**Verify:** `kubectl get pdb -A`; `kubectl -n argocd get deploy,statefulset` shows HA replicas;
`task argocd:bootstrap:verify`; etcd metrics visible in Prometheus and rules loaded; render an app
containing a `*.sops.yaml` through the CMP; `task dev:validate:ci` clean.

**Rollback:** revert the PR; `task dev:stop` if branch testing was used. ArgoCD HA changes to the
bootstrap Helm release may need `task argocd:bootstrap` to re-apply — do this only with a known
good values template.

**Gate:** full cluster access; branch testing (`task dev:start` → `task dev:stop`) recommended.

______________________________________________________________________

## Phase 3 — Storage tiers, generalization & off-node backups

**Objective:** remove the remaining node-pinned PVCs, introduce a non-replicated but
schedule-backed-up class, and make data recoverable off-cluster with Longhorn-native backups.

1. Re-confirm the settled decisions at execution time: **D2** (NAS target), **D8** (minimal backup
   tier), **D9** (migrate all `node-local` claims), and **D1** ([Storage tiers](#storage-tiers)).
2. Create the `longhorn-backup` class and its dedicated backup job group as described in
   [Storage tiers](#storage-tiers), configure `defaultBackupStore.backupTarget` for
   `192.168.1.3:/media/nas` and its `backupTargetCredentialSecret` (1Password → `ExternalSecret` →
   `longhorn-system`). **Backups must run off-peak** (proposed daily 03:00) so they do not compete
   with replication, ingress, and etcd peer traffic on the shared 2.5 GbE link; confirm the window
   against the Phase 0 backup-path baseline before setting the cron. Verify the class exists,
   `recurringJobSelector` resolves, and a first backup lands on the NAS. Snapshots from Phase 1 live
   on the same three nodes and are **not** a substitute. Off-site durability is deliberately
   deferred to Phase 5.
3. Make `longhorn` the default StorageClass (`persistence.defaultClass: true`,
   `defaultClassReplicaCount: 3`) and keep `node-local` for scratch workloads. Confirm the
   capacity math: 3 replicas means roughly one third of raw capacity is usable, and replica
   rebuilds share the 2.5 GbE link with ingress and east-west traffic. `longhorn-backup` is the
   intended escape hatch when that cost is not justified.
4. Migrate PVCs one app group per PR, in this order: Authentik PostgreSQL (the fail-closed auth
   upstream), `lunchmoney`, `agentsview`, `camply-dev`, then the agent homes (`openclaw`, `herdr`,
   `t3code`, `rex`), `homeassistant`, `ntfy`, `radar`, and `pomerium`, then observability
   (Prometheus 30Gi, Loki 10Gi). **D8 decided the minimal tier**: only agent workspaces
   (`herdr`, `t3code`) and observability history (Prometheus 30Gi, Loki 10Gi) go to
   `longhorn-backup`; all other claims — including Home Assistant, `ntfy`, Radar, and `pomerium` —
   go to `longhorn`. No `node-local` stateful claims remain (D9). Each migration follows the Phase 1
   Camply procedure: new claim name, pause writes, copy, verify, retain the old claim.
5. Confirm `recurringJobSelector` resolves for every `longhorn-backup` volume (no per-PVC
   manifests needed), and add a Longhorn restore for at least the three PostgreSQL databases and
   one `longhorn-backup` volume. Execute restores into empty PVCs with checksum verification and
   record the observed RPO/RTO.

**Verify:** one app at a time — drain its node, confirm a `longhorn` pod reattaches a healthy
volume on a surviving node; backup jobs succeed on `longhorn-backup` and snapshot jobs on
`longhorn`; both restore drills pass; no `Pending` PVCs; no `longhorn-backup` PVC without a
schedule.

**Rollback:** revert the default-class change and point apps back at retained `node-local` claims;
keep backup jobs running so rollback has a recovery point.

**Gate:** full cluster access, 1Password, NAS/S3 credentials.

______________________________________________________________________

## Phase 4 — Control-plane DR, auth path, image mirror

**Objective:** protect against failures that Git alone cannot fix, then remove the remaining auth
and image-pull SPOFs. Each item is a separate PR.

1. Schedule `talosctl etcd snapshot` to the backup target with retention; document the etcd
   restore procedure in [Storage, Backups & DR](STORAGE-AND-BACKUPS.md). Run a full DR drill
   (`task bootstrap:talos` → `task bootstrap:apps`) only in an explicitly approved maintenance
   window — it is destructive.
2. Migrate Authentik's PostgreSQL to Longhorn (Phase 3 already covers it) and finish the
   `authentik-retire-pomerium` branch after the Authentik path is accepted. Note
   `specs/008-authentik-auth/spec.md` requires fail-closed behavior when the embedded proxy is
   unavailable, and app `CiliumNetworkPolicy` resources allowlist specific proxies — any new
   access path needs explicit policy updates.
3. **D3 decided the hybrid path**: introduce CloudNativePG `Cluster` resources (`instances: 3`,
   quorum-based synchronous replication) for **Authentik's PostgreSQL first** (the fail-closed auth
   upstream), then `camply` (already touched by Phase 1). Leave `lunchmoney` and `agentsview` on
   Longhorn-only unless a drill shows a gap. Keep Longhorn as the volume layer and treat each
   database as its own PR with a restore test. With **D2 = NAS (NFS)**, prefer `ScheduledBackup`
   with `method: volumeSnapshot` (the `VolumeSnapshotClass` from Phase 2 makes this possible) over
   `barmanObjectStore`, which expects an S3-compatible object store.
4. Deploy Spegel as a peer-to-peer registry mirror so pod restarts during a GHCR/Docker Hub
   outage still have image layers. The containerd prerequisite
   (`discard_unpacked_layers = false`) is already in
   `talos/patches/global/machine-files.yaml`; Spegel also requires the CRI registry
   `config_path` (`/etc/containerd/certs.d`), so this needs a small Talos machine-config patch.

**Verify:** snapshot/restore drill; Postgres failover drill; protected apps reachable after
Authentik pod rescheduling; image pull with the upstream registry temporarily unreachable.

**Rollback:** revert each PR independently; keep Pomerium and its retained PVC until the
`authentik-retire-pomerium` rollback window closes (see [Authentik migration](AUTHENTIK-MIGRATION.md)).

**Gate:** full cluster access; maintenance window for DR and database changes.

______________________________________________________________________

## Phase 5 — Observability HA & edge redundancy

**Objective:** keep visibility during an incident and reduce correlated physical/cloud failures.
Lower priority than Phases 1–4; schedule after the acceptance matrix is mostly green.

1. Prometheus: two replicas (duplicate scrape, deduplicated alerts) or Thanos/Mimir remote write;
   Alertmanager: three gossip members so Slack notifications survive a node loss; Loki: move off
   `SingleBinary` / `replication_factor: 1` or at minimum put its PVC on Longhorn.
2. `k8s-gateway`: second replica and a second LAN DNS IP configured on the router, so
   `192.168.1.146` is not the only internal resolver.
3. Cloudflare Tunnel: a second independent tunnel (or a documented LAN/Tailscale fallback for
   critical apps), noting `DNSEndpoint/cloudflare-tunnel` currently points at one tunnel ID.
   Any new ingress path must be added to the relevant `CiliumNetworkPolicy` allowlists.
4. Consider a break-glass access path for protected apps; this is a design change to the
   fail-closed Authentik spec, not a config tweak.
5. Physical: UPS on all three nodes plus the router/switch, a second switch, a cold spare node and
   disk. If a second NIC is available, evaluate Talos bonding (active-backup/LACP) — with one
   NIC per node today, a link failure isolates a node.
6. Revisit the deferred half of **D2**: decide whether off-site durability is now required and, if
   so, add a second Longhorn backup target (R2/S3) alongside the NAS. Record the decision even if
   the answer is no.

**Verify:** alerts still fire during a node drain; LAN DNS resolves through either resolver;
apps reachable through the fallback path.

**Rollback:** revert PRs; keep the original tunnel and DNS entries as fallback.

**Gate:** full cluster access; physical access and hardware purchase for item 5.

______________________________________________________________________

## Phase 6 — Validation & sign-off

1. Run the chaos drill: `kubectl drain <node> --ignore-daemonsets --delete-emptydir-data`, then
   follow the [node-loss runbook](#failover-behavior): time each automatic step, record which steps
   needed manual intervention, and verify PDB behavior, Longhorn reattach, ArgoCD reconciliation,
   ingress, auth, alerting, and that `task dev:stop` has restored reconciliation to `main`.
2. Walk the acceptance matrix below and record results in the Phase 6 PR.
3. Update `README.md`, [Architecture](ARCHITECTURE.md), [Storage, Backups & DR](STORAGE-AND-BACKUPS.md),
   [Networking & DNS](NETWORKING.md), and [Observability](OBSERVABILITY.md) to describe the final
   state, including the three storage tiers and which apps remain deliberately single-replica and
   why.
4. Repeat the Phase 0 benchmarks and record Longhorn rebuild time after a simulated replica loss.
   Compare against the baselines; drop any optional optimization without a measured improvement or
   with an unexplained regression.

**Verify:** acceptance matrix results and benchmark comparison attached to the Phase 6 PR;
`task lint` and `task dev:validate` clean.

**Rollback:** `kubectl uncordon <node>` after the drill; revert any optimization PR whose benchmarks
regressed.

**Gate:** full cluster access; `juftin` sign-off for the destructive drain and DR drill.

______________________________________________________________________

## Acceptance matrix

| Scenario                                             | Expected result                                                                                             | Proven by   |
| ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------- | ----------- |
| One node powered off                                 | etcd keeps quorum; DNS, ingress, auth, GitOps keep serving                                                  | Phases 2, 6 |
| One node drained for upgrade                         | PDBs throttle evictions; no simultaneous loss of DNS/ingress/auth                                           | Phases 2, 6 |
| Stateful app pod on a failed node (`longhorn` class) | Reschedules on a surviving node with a healthy Longhorn volume                                              | Phases 3, 6 |
| `longhorn-backup` volume lost with its node          | Restored from the last off-node backup within the recorded RPO/RTO; no live failover expected               | Phases 3, 6 |
| Every `longhorn-backup` PVC                          | `recurringJobSelector` attaches the backup job; backups land on the target                                  | Phase 3     |
| One data disk lost                                   | Longhorn rebuilds the third replica; an alert fires                                                         | Phases 2, 3 |
| Longhorn rebuild or backup window under way          | etcd peer/fsync latency stays within the Phase 0 baseline, quorum holds, and ingress plus auth keep serving | Phases 3, 6 |
| Accidental deletion / bad upgrade                    | Restore from etcd snapshot or off-node backup succeeds                                                      | Phases 3, 4 |
| PostgreSQL primary lost                              | Automatic failover with quorum-based synchronous replication                                                | Phase 4     |
| `repo-server` pod lost                               | SOPS/CMP rendering continues; Applications stay Synced                                                      | Phase 2     |
| External registry unreachable                        | Image layers served from the local mirror                                                                   | Phase 4     |
| SQLite / single-writer apps                          | Still exactly one replica; no split-brain                                                                   | All phases  |
| Talos API VIP or Cilium L2 announcer failure         | A new leader is elected and ingress re-converges without manual action                                      | Phases 2, 6 |

Failover mechanics, automatic-versus-manual behavior per tier, and the node-loss runbook are in
[Failover behavior](#failover-behavior).

______________________________________________________________________

## Decisions

**Settled decisions**: D1 (Longhorn-native backups, never VolSync on the same PVC), D2 (NAS target
first, off-site question deferred to Phase 5), D3 (hybrid CNPG: Authentik first, then Camply), D4
(deploy Spegel), D8 (minimal `longhorn-backup` tier), and D9 (migrate all `node-local` claims).
VolSync is reserved for any `node-local` leftovers and future cross-cluster replication. **Still
open**: D5, D6, D7, and D10, plus the optional-backlog go/no-go calls.

| ID  | Decision                              | Options                                                         | Resolution                                                                                                                                                                                                                                                                     |
| --- | ------------------------------------- | --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| D2  | Backup target                         | Ubuntu NAS `192.168.1.3:/media/nas` vs Cloudflare R2 / S3       | **Decided: NAS first.** Fast local restores, no new credentials or cost; off-site durability revisited in Phase 5 item 6.                                                                                                                                                      |
| D3  | PostgreSQL strategy                   | Longhorn-only vs CloudNativePG                                  | **Decided: hybrid.** CNPG 3-instance clusters for Authentik first, then Camply; Lunch Money and AgentsView stay Longhorn-only unless a drill shows a gap.                                                                                                                      |
| D4  | Spegel mirror                         | Deploy vs skip                                                  | **Decided: deploy** (Phase 4). Talos needs the chart's `containerdRegistryConfigPath: /etc/cri/conf.d/hosts` and a PSA-privileged namespace; `discard_unpacked_layers = false` is already in `talos/patches/global/machine-files.yaml`, so no Talos config change is required. |
| D5  | Second tunnel / break-glass path      | Add vs accept Cloudflare/Google dependency                      | Open. Recommendation: second tunnel yes; break-glass needs a fail-closed auth spec change. Blocks Phase 5.                                                                                                                                                                     |
| D6  | Hardware                              | UPS, second switch, spare node, NIC bonding                     | Open. Recommendation: UPS first, defer the rest; decide before Phase 5 item 5 using Phase 3/4 results.                                                                                                                                                                         |
| D7  | 1Password Connect replicas            | Keep single (current spec) vs spec change to 2                  | Open. Recommendation: keep single; ESO caches Secrets. Not an availability blocker.                                                                                                                                                                                            |
| D8  | Which workloads use `longhorn-backup` | Minimal cold data vs all cold data vs everything on `longhorn`  | **Decided: minimal.** Agent workspaces (`herdr`, `t3code`) and observability history (Prometheus, Loki) only; databases, auth, app homes, Home Assistant, `ntfy`, Radar, and `pomerium` stay on `longhorn`.                                                                    |
| D9  | Remaining `node-local` PVCs           | Scratch/ephemeral vs VolSync `ReplicationSource` vs migrate all | **Decided: migrate all.** Phase 3 moves the whole inventory; VolSync only if a claim genuinely cannot move. Closes G2 cleanly.                                                                                                                                                 |
| D10 | etcd metrics scrape                   | `kubeEtcd` chart config vs custom `ServiceMonitor`              | Open. Recommendation: custom `ServiceMonitor` for the Talos etcd endpoint (`:2381`); verify scrape targets in Phase 2. Blocks Phase 2 step 4.                                                                                                                                  |

### Still to settle before execution

**Optional backlog items** (MTU, NodeLocal DNSCache, Longhorn rebuild tuning, `dataLocality`, Envoy
outlier detection, off-node backups for the `longhorn` class, Reloader scoping, Prometheus
consolidation, recording rules) are each go/no-go decisions. They need a Phase 0 baseline and a
measured improvement, and are tracked in [Optional backlog](#optional-backlog-performance-efficiency--failover-extras)
rather than as numbered decisions.

**Values to fill in during their phases** — no design decision needed, but acceptance criteria are
qualitative without them: `longhorn-backup` backup cron and retention (this sets RPO, and the cron
**must be off-peak**), target RPO/RTO numbers for the acceptance matrix, etcd snapshot schedule and
retention,
`VolumeSnapshotClass`/class/group names, the second LAN DNS resolver IP, the NIC name for
`spec.interfaces`, `minAvailable` per PDB, a capacity budget (3× replication with 200%
overprovisioning), and the rollback-window duration.

**Approvals / human-in-the-loop** (`juftin`): the destructive DR drill (`task bootstrap:talos`), the
`kubectl drain` chaos test, Talos schematic and kubelet config applies on all three nodes,
`task argocd:bootstrap` re-apply, and any change to the fail-closed Authentik auth spec. Nothing in
this plan executes before those are granted.

**Contingency**: if PR #354 cannot be rebased (draft, conflicting, ~30 commits behind `main`),
recreate its Talos prerequisites, ApplicationSet wiring, `RecurringJob`s, and Camply migration as
fresh PRs in that order. Phase 1 depends on the rollout, not on that specific PR.

______________________________________________________________________

## Optional backlog (performance, efficiency & failover extras)

Not part of the required phases. Each is independently reversible and needs a before/after benchmark
from Phase 0.

| Option                                                                                                                                                                         | Category                  | Gain                                                                                        | Cost / risk                                                                                                                                                                                                                         | Suggested phase |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------- | ------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------- |
| Longhorn rebuild tuning (`replica-rebuild-concurrent-sync-limit` > 1 for scale rebuilding, `replica-replenishment-wait-interval`, `concurrent-replica-rebuild-per-node-limit`) | Failover speed            | Shorter degraded-volume window after a disk/node loss                                       | More CPU and disk I/O on source/destination replicas during rebuild; a short wait interval (default 600s) can trigger full rebuilds instead of reusing failed replicas; high per-node rebuild limit (default 5) can overload a node | Phase 3         |
| `dataLocality: best-effort` on the 3-replica class                                                                                                                             | Speed                     | Co-locates a replica with its workload pod                                                  | `strict-local` requires `numberOfReplicas: 1`, ignores CSI topology, and a displaced replica is marked Stopped — avoid on `longhorn-backup` when failover matters                                                                   | Phase 3         |
| Off-node backup group for the `longhorn` class too                                                                                                                             | Redundancy                | Protects 3-replica volumes from corruption, accidental deletion, and site loss              | Extra backup traffic/storage; the selector must then also list the snapshot jobs explicitly (job-group gotcha above)                                                                                                                | Phase 3         |
| Jumbo MTU (9000) on the storage LAN                                                                                                                                            | Speed                     | Better Longhorn replication throughput over 2.5 GbE                                         | All NICs and the switch must support it; PMTUD problems on the Cloudflare Tunnel/internet path; touches Talos `networkInterfaces[].mtu` and Cilium MTU                                                                              | Phase 5         |
| NodeLocal DNSCache via Cilium `localRedirectPolicies` (already enabled)                                                                                                        | Speed / DNS resilience    | Lower DNS latency; cached answers survive a CoreDNS restart                                 | Interacts with the fixed CoreDNS ClusterIP `10.43.0.10`, `autopath`, and `serve_stale`; test carefully                                                                                                                              | Phase 5         |
| Envoy `BackendTrafficPolicy` outlier detection / circuit breaking, `envoyDeployment.replicas: 3` with topology spread                                                          | Failover                  | Faster ejection of unhealthy backends; one Envoy pod per node                               | More Envoy pods; retries (2 on reset) and `drainTimeout: 180s` are already tuned                                                                                                                                                    | Phase 5         |
| Rolling upgrade runbook: `task talos:upgrade-node` / `task talos:upgrade-k8s` one node at a time with PDB and etcd quorum checks                                               | Failover                  | Turns upgrades into a repeatable failover exercise instead of a correlated outage           | Console access and a maintenance window                                                                                                                                                                                             | Phase 6         |
| Radar `get_rightsizing` (`scope: cluster`) + `top_resources`                                                                                                                   | Efficiency                | Right-size requests/limits; find limit conflicts and 7-day OOM patterns                     | Read-only analysis, no new components                                                                                                                                                                                               | Phase 0 / 6     |
| Scope `reloader.stakater.com/auto` annotations                                                                                                                                 | Efficiency / availability | Avoids needless `Recreate` restarts of singleton apps on unrelated ConfigMap/Secret changes | Per-app annotation review                                                                                                                                                                                                           | Phase 2         |
| Consolidate per-app Prometheus/Valkey (`camply`, `camply-dev`) into the platform stack                                                                                         | Efficiency                | Fewer duplicate stateful workloads and PVCs                                                 | Larger refactor touching app charts; defer                                                                                                                                                                                          | Phase 5+        |
| Recording rules / retention tuning instead of tightening `serviceMonitorSelectorNilUsesHelmValues: false`                                                                      | Efficiency                | Lower scrape and cardinality cost                                                           | Narrowing the selector risks missing monitors                                                                                                                                                                                       | Phase 5         |

### Already tuned — don't regress

Cilium `kubeProxyReplacement`, `socketLB`, DSR + maglev load balancing, `autoDirectNodeRoutes`,
`bpf.masquerade`, and `localRedirectPolicies`; Talos kubelet `serializeImagePulls: false`, QUIC
rmem/wmem sysctls, `tcp_slow_start_after_idle: 0`, and NTP; CoreDNS `serve_stale`, `prefetch`,
`autopath`, and `loadbalance`; Envoy HTTP/3, Zstd telemetry compression, 2 retries on reset, and a
180s drain timeout; cloudflared QUIC with post-quantum and 2 connectors. These are already
performance-positive — measure before changing any of them.

### Measurement

Phase 0 records `iperf3` node-to-node throughput, `fio` results on `node-local` and later both
Longhorn classes, image pull time, and DNS lookup latency. Phase 6 repeats them and records
Longhorn rebuild time after a simulated replica loss. An optional item only merges if it shows a
measured improvement, or at least no unexplained regression.

______________________________________________________________________

## Existing work to reuse

| PR / branch                                                                                                                 | Use in this plan                                                            |
| --------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| [PR #354](https://github.com/juftin/home-ops/pull/354) `replicate-camply-pvc` (draft, conflicting)                          | Base of Phase 1 — rebase, do not rewrite from scratch                       |
| [PR #346](https://github.com/juftin/home-ops/pull/346) `docs-talos-provisioning`                                            | Provisioning notes for Phase 1/5 node work                                  |
| [PR #276](https://github.com/juftin/home-ops/pull/276) single-app ArgoCD branch testing                                     | Reduces blast radius for Phases 1–3                                         |
| [PR #288](https://github.com/juftin/home-ops/pull/288) argo-cd 10.x chart                                                   | Vehicle for Phase 2 ArgoCD HA values                                        |
| [PR #292](https://github.com/juftin/home-ops/pull/292) kube-prometheus-stack 93.x                                           | Vehicle for Phase 5 observability HA                                        |
| [PR #311](https://github.com/juftin/home-ops/pull/311) Postgres 19                                                          | Coordinate with Phase 4 CNPG work                                           |
| `authentik-retire-pomerium` (local branch, unmerged)                                                                        | Phase 4 auth-path simplification                                            |
| [PR #339](https://github.com/juftin/home-ops/pull/339) / [PR #340](https://github.com/juftin/home-ops/pull/340) Gitea / ARC | Defer until Phase 3 lands — they add more single-replica `node-local` state |

______________________________________________________________________

## Definition of done

- [ ] Phases 0–3 merged with `task lint` and `task dev:validate` clean on each PR.
- [ ] `longhorn-backup` exists with an enforced backup schedule, and a restore from it passed.
- [ ] Phases 4–5 decisions recorded and the agreed items implemented.
- [ ] Acceptance matrix fully exercised and results recorded.
- [ ] `task dev:stop` run after every branch test; ArgoCD reconciles `main`.
- [ ] No plaintext secrets; all `*.sops.yaml` encrypted; no direct `kubectl apply` used for testing.
- [ ] Documentation matches the final cluster, including the deliberately single-replica apps.
