# Cluster HA Decisions — Phase 0 Baseline & Per-Application Record

> Single source of truth for Phase 0 inspection evidence and per-application HA decisions
> (see [Cluster HA & Redundancy Plan](CLUSTER-HA-PLAN.md)). Updated in each phase PR; decisions
> must not be scattered across PR descriptions. Nothing in this file changes cluster state.

**Status:** DRAFT — Phase 0 inspection complete (`2026-12-19`), operator sign-off pending.
**Method:** read-only `kubectl` / `talosctl` / Prometheus queries / Radar MCP read tools only.
No `kubectl apply`, no secret values printed, no ephemeral pods, no cluster writes.

**Worktree caveat (read first):** this draft lives on branch `home-ops-ha-phase0` stacked on the
PR #379 branch (`cluster-ha-redundancy-options` in the `jufty-bot` fork), whose base is
`53be156` (#378). At inspection time that branch had diverged 4/4 from `origin/main`
(`e502cf1`, #382): the live cluster reconciles `main`, so **live-cluster observations below are
newer than the Git state in this worktree**. Rebase this branch (and #379) onto current `main`
before any Phase 1+ manifest work, and re-check any row that cites `main`-only state
(notably Authentik, which is live and `21h` old but absent from this worktree's tree).

## Access verified

| Capability                                | State                                                                                                                                      |
| ----------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `kubeconfig` (context `admin@kubernetes`) | Present; API `https://192.168.1.145:6443`; `/readyz` = `ok`                                                                                |
| `age.key`                                 | Present at repo root (symlinked into worktree); not printed                                                                                |
| `talos/clusterconfig/talosconfig`         | Was missing; regenerated via `task talos:generate-config`; `talosctl config info` OK, cert expires `2027-12-19`                            |
| Tools                                     | `kubectl` v1.37.4 (client) / cluster v1.36.5; `talosctl` client v1.14.8 → server v1.13.12 (version-skew warning only); `talhelper` present |
| `iperf3`                                  | **Not installed on operator host** — blocks Phase 0 steps 5–6 benchmarks (see Remaining gate)                                              |

## Baseline snapshot (live cluster, 2026-12-19)

### Nodes, Talos, etcd

| Node                    | IP              | Age  | Disks (`talosctl get disks`)                              | `/var/mnt/storage` (1 TB NVMe) | NIC                   |
| ----------------------- | --------------- | ---- | --------------------------------------------------------- | ------------------------------ | --------------------- |
| `hp-elitedesk-800-g6-1` | `192.168.1.55`  | 301d | 256GB SK hynix PC711 (install) + 1TB Crucial P3 Plus      | 152.06 GiB used / **15.2%**    | `enp3s0` up, MTU 1500 |
| `hp-elitedesk-800-g6-2` | `192.168.1.179` | 9d   | 256GB SK hynix PC711 (install) + 1TB Sandisk Optimus 5100 | 19.25 GiB used / **1.9%**      | `enp3s0` up, MTU 1500 |
| `hp-elitedesk-800-g6-3` | `192.168.1.154` | 9d   | 256GB KIOXIA (install) + 1TB Sandisk Optimus 5100         | 19.65 GiB used / **2.0%**      | `enp3s0` up, MTU 1500 |

- All 3 nodes: `control-plane`, schedulable, Talos v1.13.12, Kubernetes v1.36.5, Ready.
  `talosctl health` passed etcd/member consistency, apid, kubelet and boot-sequence checks
  (kube-proxy/CoreDNS checks report `SKIP` in this Talos version).
- etcd: 3 voting members, no learners; leader on `hp-elitedesk-800-g6-3`; DB 134MB, 26MB
  (19.6%) in use; raft index == applied index (`187995970`), no errors. Quorum tolerates
  exactly one node loss, as designed.
- Talos image: identical schematic (`37656798…`) on all three nodes, with
  `customization: {}` — **no Talos extensions installed** (no `iscsi-tools` /
  `util-linux-tools`); no kubelet `extraMounts` in live `KubeletConfig` or machine config.
  `talconfig.yaml` likewise declares no extensions. This confirms the plan's Phase 1
  prerequisite is still entirely outstanding.
- NIC negotiated speed: **inconclusive from Talos resources.** `enp3s0` is up / link carriers
  traffic, but `EthernetStatus` reports `linkState: false`, `duplex: Unknown` and no speed on
  all three nodes (resource recreated at boot `2026-12-18T18:05Z`). Do not record "2.5 GbE
  verified" from this — confirm at the switch or via an `iperf3` run in a later phase.
  `eno1` and `bond0` are down/unused on every node. Persistent disk IDs (`/dev/disk/by-id/…`)
  are used in `talconfig.yaml` — invariant satisfied.

### GitOps (ArgoCD)

- `home-ops-root` and the `home-ops` ApplicationSet both target `refs/heads/main` — no branch
  testing in progress; reconciliation is on `main` as expected.
- All **36 Applications Synced + Healthy** (incl. `authentik`, `camply-dev`, `homeassistant`,
  `volsync`, `snapshot-controller`, `local-path-provisioner`). No `longhorn` Application.
- ArgoCD itself is single-replica everywhere (server, repo-server, redis, dex,
  notifications, applicationset; application-controller StatefulSet 1/1) — non-HA defaults,
  as the plan states. The single `repo-server` pod runs 2/2 containers
  (`repo-server` + `cmp-kustomize-substitute-secret-domain.enable` sidecar). Note: repo-server
  is 14d old while sibling pods restarted 12h ago — the SOPS/CMP sidecar is on the running pod.

### Storage

- Only StorageClass: `node-local` (default, `local-path-provisioner`, WaitForFirstConsumer).
  **No `longhorn` classes, no `longhorn-system` namespace, no Longhorn CRDs**
  (`volumes.longhorn.io` etc. absent). No `VolumeSnapshotClass` objects despite the
  snapshot-controller CRDs being installed. VolSync controller is installed but there are
  zero `ReplicationSource` / `ReplicationDestination` / `VolumeSnapshot` objects.
- 27 Bound PVCs, all `node-local`, all RWO. **22 of 27 Bound PVs are pinned to
  `hp-elitedesk-800-g6-1`** (by PV `nodeAffinity.…kubernetes.io/hostname`), 4 to `-g6-3`,
  1 to `-g6-2` (Home Assistant). This explains the disk skew above: node 1 holds almost all
  state and is 15.2% full while nodes 2/3 are ~2% — node 1 is also the largest blast radius.
- 4 **Released** PVs retain deleted claims: `paseo/paseo-workspace` (20Gi),
  `paseo/paseo-home` (5Gi), `hermes-agent/hermes-agent` (10Gi), and old
  `openclaw/openclaw` (10Gi, superseded by `openclaw-home`). Namespaces `paseo` and
  `hermes-agent` still exist with zero pods/workloads/PVCs.
- `security` namespace contains **one orphan Bound PVC** and nothing else:
  `data-authentik-postgresql-0` (8Gi, 290d, pinned to `g6-1`) — the pre-migration Authentik
  database. The live Authentik PostgreSQL is `authentik/data-authentik-postgresql-0`
  (also 8Gi, pinned to `g6-3`, 21h old). Do not delete the `security` claim until the
  operator confirms the new Authentik DB is the system of record (rollback window).
- Per-PVC actual usage: **not measurable from current Prometheus** (`kubelet_volume_stats_*`
  series are absent — 0 series returned). Declared sizes total ~170Gi Bound. Measure via
  pod exec or by enabling volume-stats scraping in a later, approved phase. Node-level
  filesystem usage (above) is the only usage evidence available read-only.

### Workloads & scheduling

- 103 pods, all Running/Ready (0 non-Running); Radar `issues` = 0, no Warning events.
- **Only one PDB in the cluster:** `authentik/authentik-postgresql` (`maxUnavailable: 1`,
  chart-generated). No custom `PriorityClass` (only `system-node-critical` /
  `system-cluster-critical`). Sampled Deployments (echo, coredns, pomerium, herdr, t3code,
  workspace) have **no topology spread, no priorityClass, no podAntiAffinity**; Authentik
  server (2 replicas) has only a *preferred* podAntiAffinity. `Recreate` singletons confirmed
  for pomerium, herdr, t3code, workspace (and per plan: homeassistant, ntfy, openclaw, rex, radar).
- Multi-replica today: authentik-server 2, coredns 2, cloudflare-tunnel 2, envoy-external 2,
  envoy-internal 2, external-secrets-webhook 2. Everything else is 1 replica.
- Empty namespaces (0 pods, 0 Deployments): `paseo`, `hermes-agent`, `cilium-secrets`,
  `oauth-pages`, `agent-tools` (ConfigMaps only, per plan). Candidates for cleanup — operator call.

### Networking, ingress, auth

- Gateways Programmed: `envoy-external` `192.168.1.148`, `envoy-internal` `192.168.1.147`;
  LB services also `k8s-gateway` `192.168.1.146` (LAN DNS) and `pomerium-proxy` `192.168.1.149`.
  Cilium LB pool is `192.168.1.0/24` (L2 announcements; no BGP).
- **Auth cutover is dual-path, not complete:** Authentik HTTPRoutes exist (`auth` for
  `auth.juftin.dev`, `authentik-protected` for the same 8 hostnames: agentsview, herdr,
  openclaw, t3code, workspace, argocd, grafana, radar — created 21h ago), **and** Pomerium
  Ingresses still serve those exact 8 hostnames at `192.168.1.149` (31d old). Until the
  Pomerium ingresses/routes are retired, Pomerium remains a live auth path — Phase 4 must
  treat removal as its own gated step, not assume it already happened.
- 13 `CiliumNetworkPolicy` objects (agentsview ×2, authentik ×3, camply-dev, herdr,
  homeassistant, openclaw, radar, rex, t3code, workspace). No `pomerium` CNP queried in the
  sample — confirm allowlist coverage when touching ingress paths.
- Tailscale: operator + 5 userspace StatefulSets (agentsview-db, homeassistant, lunchmoney,
  ntfy, t3code) with matching `tailscale` Ingresses. Radar audit flags these containers as
  privileged / `allowPrivilegeEscalation` unset (7 Security findings, see below) — expected
  for userspace-proxy mode; record as accepted-risk or tighten in a security pass, not Phase 1.
- ExternalSecrets: 19 objects, all from the `onepassword` ClusterSecretStore, all synced
  within the last hour (names/statuses only; values never printed).

### Observability

- 57 ServiceMonitor/PodMonitor/PrometheusRule objects. Only firing alert: `Watchdog`
  (expected, `severity: none`). No Warning events in-cluster.
- `kubeEtcd` scraping remains off per plan (no etcd alerts found) — Phase 2 item stands.
- Prometheus (30Gi, `g6-1`), Loki SingleBinary (10Gi, `g6-1`), Alertmanager (ephemeral,
  1 replica) — all single-node as the plan describes.
- Radar MCP (read-only via port-forward): cluster overview 3/3 nodes Ready, 103/103 pods
  healthy, 0 issues; `get_cluster_audit` severity=high: **15 findings** (8 Reliability —
  `:latest` image tags on camply-dev ×4, rex, herdr, openclaw, t3code; 7 Security —
  Tailscale privileged/allowPrivilegeEscalation). `get_rightsizing` (7d, partial scan,
  low sample coverage ~6%): 50 of 78 workloads evaluated, 40 classified "increase",
  6 in-range, 4 review — **indicative only**, do not act on requests/limits from this scan
  without a fuller window.

## Answers to the plan's six inspection questions

1. **Is Longhorn reconciled?** No — entirely absent: no Application, no namespace, no CRDs,
   no `longhorn` StorageClass, no backup target. Talos extensions and kubelet `extraMounts`
   also absent (empty schematic customization). Phase 1 starts from zero.
2. **Extensions / etcd / 2.5 GbE / NAS NIC?** Extensions: none on any node. etcd: healthy
   3-member quorum, leader on `g6-3`, no errors. NIC speed: **unverified** — `enp3s0` up on
   all nodes but Talos `EthernetStatus` reports no link/speed; confirm via switch/`iperf3`.
   NAS NIC speed and NFS export options: **unknown** (no NAS access from here).
3. **PVC usage vs declared?** Declared Bound total ~170Gi across 27 claims, 22 pinned to
   `g6-1`; node storage disks 15.2% / 1.9% / 2.0% used. Per-claim usage unavailable from
   Prometheus (no volume-stats series). No `Pending` claims. 4 Released PVs + 1 orphan
   `security` Bound PVC are leftovers, not live state.
4. **PDBs / spread / priority / probes / replicas?** 1 PDB total (authentik-postgresql,
   chart-generated); no custom priority classes; no topology spread in sampled workloads;
   only Authentik server has (preferred) anti-affinity. Recreate singletons: pomerium,
   herdr, t3code, workspace (+ plan list). LB IPs in use: `.146` k8s-gateway, `.147`
   envoy-internal, `.148` envoy-external, `.149` pomerium-proxy; API VIP `.145`.
   `.150`–`.153`, `.155`+ not observed in use (verify before allocating).
5. **Live ingress/auth path & ArgoCD HA?** Dual-path: Authentik HTTPRoutes (21h) **and**
   Pomerium Ingresses (31d) both claim the same 8 hostnames — cutover incomplete.
   ArgoCD is fully single-replica (non-HA); SOPS/CMP sidecar present on the one repo-server.
   All 19 ExternalSecrets synced from 1Password. CNP allowlists exist for 9 app namespaces.
6. **NAS reachable/writable from all nodes?** Partially verified: `192.168.1.3` answers ICMP
   from the operator host (0.79ms avg, 0% loss), like all three nodes (0.63–0.80ms).
   Node→NAS throughput, NAS NIC speed, NFS export (`sync`?) and writability from the nodes
   are **not yet verified** — needs `iperf3` (not installed here) and NAS-side access.

## Performance baselines recorded (2026-12-19)

| Measurement                                  | Result                                                   | Notes                                     |
| -------------------------------------------- | -------------------------------------------------------- | ----------------------------------------- |
| DNS lookup via k8s-gateway (`192.168.1.146`) | 1ms (`dig`, NOERROR)                                     | Single sample                             |
| ICMP operator→nodes                          | 0.63ms / 0.63ms / 0.80ms avg                             | `.55` / `.179` / `.154`                   |
| ICMP operator→NAS `.3`                       | 0.79ms avg, 0% loss                                      | Same LAN segment                          |
| etcd `members` RPC from operator             | ~70ms wall ×3 (incl. client startup)                     | Crude proxy only — not peer/fsync latency |
| Node CPU/MEM (`kubectl top`)                 | 4–6% CPU, 21–29% MEM                                     | Headroom exists on all nodes              |
| Busiest pods                                 | camply-worker 405m/882Mi, openclaw 1930Mi, t3code 1352Mi | `kubectl top pods -A`                     |

**Not measured (Phase 0 steps 5–6, blocked):** node-to-node and node→NAS `iperf3`
(no `iperf3` on operator host; Talos has no iperf server by default — an approved,
temporary benchmark pod or NAS-side run is needed); `fio` on `node-local` (needs a pod on
the node); image-pull time; etcd peer/fsync latency under load. Record these before
choosing backup cadence (Phase 3) or claiming 2.5 GbE end-to-end.

## Per-application decision record

Tiers/replicas/backups follow the plan's uniform rules and defaults (D1 Longhorn-native
backups, D8 minimal `longhorn-backup` set, D9 migrate all `node-local` claims). Backup
cron/retention and numeric RPO/RTO targets are **not yet set** — they need the Phase 0
backup-path baseline above. `Evidence & sign-off` = this inspection; sign-off is pending
operator review for every row.

| App                                                            | Tier (target)                                     | Replicas & PDB (target)                                                                | Backup / RPO / RTO (target)                                 | Ingress & policy (target)                                                               | Evidence & sign-off                                                                                                                    |
| -------------------------------------------------------------- | ------------------------------------------------- | -------------------------------------------------------------------------------------- | ----------------------------------------------------------- | --------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `agentsview`                                                   | `longhorn` (app + DB)                             | DB 1×Recreate; app 1, PDB n/a                                                          | Longhorn snapshots; off-node copy TBD Phase 3               | Pomerium→Authentik route (set of 8)                                                     | Observed: 1Gi+10Gi `node-local` on `g6-1`; CNP ×2. Sign-off pending                                                                    |
| `camply`                                                       | `longhorn` (all claims)                           | 1× each (7 deploys); PDB n/a                                                           | Longhorn snapshots; CNPG candidate Phase 4 (D3 second)      | Public `camply.rocks` via envoy-external                                                | Observed: 10Gi+2Gi+5Gi on `g6-1`/`g6-3`. Sign-off pending                                                                              |
| `camply-dev`                                                   | `longhorn`                                        | 1× each (6 deploys)                                                                    | Longhorn snapshots; dev RPO TBD                             | `camply.juftin.dev` via envoy-external                                                  | Observed: 5Gi+1Gi+2Gi on `g6-3`. Sign-off pending                                                                                      |
| `echo`                                                         | — (stateless)                                     | Scale 2–3 + PDB `minAvailable: 1` + spread                                             | n/a                                                         | `echo` HTTPRoute exists                                                                 | Observed: 1 replica RollingUpdate, no spread/PDB. Sign-off pending                                                                     |
| `herdr`                                                        | home `longhorn`; workspace `longhorn-backup` (D8) | 1×Recreate                                                                             | Workspace: off-node backup, RPO = interval (TBD)            | Protected set of 8; CNP isolation exists                                                | Observed: 5Gi+20Gi+2Gi on `g6-1`. Sign-off pending                                                                                     |
| `homeassistant`                                                | `longhorn` (D8 minimal)                           | 1×Recreate                                                                             | Longhorn snapshots; backup copy TBD                         | Tailscale ingress + CNP restriction                                                     | Observed: 20Gi on `g6-2` (only Bound PV there). Sign-off pending                                                                       |
| `agent-tools`                                                  | —                                                 | n/a (ConfigMaps)                                                                       | n/a                                                         | none                                                                                    | Observed: empty namespace, ConfigMaps only. Sign-off pending                                                                           |
| `lunchmoney`                                                   | `longhorn` (DB + Valkey)                          | 1× each ×4 deploys                                                                     | Longhorn snapshots                                          | LAN (envoy-internal) + Tailscale                                                        | Observed: 5Gi+1Gi on `g6-1`. Sign-off pending                                                                                          |
| `ntfy`                                                         | `longhorn` (D8 minimal)                           | 1×Recreate                                                                             | Longhorn snapshots                                          | Public subs via HTTPRoute + Tailscale                                                   | Observed: 5Gi on `g6-1`. Sign-off pending                                                                                              |
| `openclaw`                                                     | `longhorn`                                        | 1×Recreate; keep existing anti-affinity                                                | Longhorn snapshots                                          | Protected set of 8; CNP isolation exists                                                | Observed: 10Gi+2Gi on `g6-1`; old `openclaw` PV Released. Sign-off pending                                                             |
| `radar`                                                        | `longhorn` (D8 minimal)                           | 1                                                                                      | Longhorn snapshots                                          | Protected set of 8; CNP ingress exists; MCP                                             | Observed: 1Gi on `g6-1`. Sign-off pending                                                                                              |
| `rex`                                                          | `longhorn`                                        | 1×Recreate                                                                             | Longhorn snapshots                                          | CNP isolation; embedded Tailscale                                                       | Observed: 10Gi on `g6-1`. Sign-off pending                                                                                             |
| `t3code`                                                       | home `longhorn`; workspace `longhorn-backup` (D8) | 1×Recreate                                                                             | Workspace: off-node backup, RPO = interval (TBD)            | Protected set + Tailscale; CNP isolation                                                | Observed: 10Gi+20Gi+2Gi on `g6-1`. Sign-off pending                                                                                    |
| `workspace`                                                    | — (stateless, Muximux)                            | Scale 2–3 + PDB + spread                                                               | n/a                                                         | Protected set of 8; CNP isolation                                                       | Observed: 1×Recreate, no PDB/spread. Sign-off pending                                                                                  |
| `auth/authentik`                                               | `longhorn`; CNPG first under D3 (Phase 4)         | Server 2 (keep preferred anti-affinity, add PDB/spread); worker 1; PG 1 + existing PDB | Longhorn snapshots; PG backup TBD                           | `auth` + `authentik-protected` HTTPRoutes live; Pomerium duplicates must retire Phase 4 | Observed: server 2/2 across `g6-2`/`g6-3`, PG on `g6-3`, only PDB in cluster. Orphan `security` PG claim — see above. Sign-off pending |
| `network/pomerium`                                             | Retain 1Gi claim through rollback window          | 1×Recreate today; retire Phase 4                                                       | n/a (delete after rollback window, operator call)           | LB `.149`; still serving 8 Ingresses — retirement is a gated Phase 4 step               | Observed: 1Gi on `g6-1`. Sign-off pending                                                                                              |
| `network/cloudflare-tunnel`                                    | — (ConfigMap rules)                               | 2 (keep); add PDB/spread Phase 2                                                       | n/a                                                         | 1 tunnel ID, 2 connectors                                                               | Observed: 2/2 RollingUpdate. Sign-off pending                                                                                          |
| `network/cloudflare-dns`                                       | —                                                 | Scale 2 + PDB (today 1×Recreate)                                                       | n/a                                                         | Gateway-label-filtered discovery — verify label present before scaling                  | Observed: 1×Recreate. Sign-off pending                                                                                                 |
| `network/k8s-gateway`                                          | —                                                 | 1 today; second resolver IP Phase 5                                                    | n/a                                                         | LAN DNS `.146`                                                                          | Observed: 1/1. Sign-off pending                                                                                                        |
| `network/envoy-gateway`                                        | —                                                 | Controller 1→PDB/spread; data plane 2×2 (keep)                                         | n/a                                                         | Gateways `.147`/`.148` Programmed                                                       | Observed: external+internal 2/2 each. Sign-off pending                                                                                 |
| `network/error-pages`                                          | —                                                 | 1 (stateless)                                                                          | n/a                                                         | HTTPRoute exists                                                                        | Observed: running. Sign-off pending                                                                                                    |
| `cert-manager/cert-manager`                                    | —                                                 | Scale 2–3 + PDB Phase 2                                                                | n/a                                                         | —                                                                                       | Observed: controller+cainjector+webhook 1×. Sign-off pending                                                                           |
| `external-secrets/onepassword`                                 | `emptyDir` cache (unchanged)                      | Keep 1 (D7 recommendation: keep single)                                                | n/a                                                         | Webhook already 2                                                                       | Observed: 1/1; all 19 ExternalSecrets synced. D7 sign-off pending                                                                      |
| `external-secrets/external-secrets`                            | —                                                 | Controller 1→scale+PDB                                                                 | n/a                                                         | —                                                                                       | Observed: controller 1, webhook 2. Sign-off pending                                                                                    |
| `kube-system/cilium`                                           | —                                                 | Agent DS (keep); operator 1→scale+PDB                                                  | n/a                                                         | L2 pool `192.168.1.0/24`                                                                | Observed: operator 1/1. Sign-off pending                                                                                               |
| `kube-system/coredns`                                          | —                                                 | 2 (keep); add PDB+spread+priority                                                      | n/a                                                         | Service `.146` via k8s-gateway                                                          | Observed: 2/2, no PDB/spread/priority. Sign-off pending                                                                                |
| `kube-system/local-path-provisioner`                           | Keep for scratch only (post-Phase 3)              | 1                                                                                      | None (scratch)                                              | Default class until Phase 3 migrates claims                                             | Observed: default `node-local`. Sign-off pending                                                                                       |
| `kube-system/reloader`                                         | —                                                 | 1 (stateless)                                                                          | n/a                                                         | —                                                                                       | Observed: 1/1. Sign-off pending                                                                                                        |
| `kube-system/snapshot-controller`, `volsync`, `metrics-server` | —                                                 | Keep 1× each; VSC added Phase 2                                                        | VolSync reserved per D1 (no dual-mechanism PVCs)            | —                                                                                       | Observed: all 1/1 Healthy; zero VolSync/VS objects. Sign-off pending                                                                   |
| `longhorn-system/longhorn`                                     | `/var/mnt/storage/longhorn` (Phase 1)             | UI 1→scale Phase 2                                                                     | n/a                                                         | —                                                                                       | Observed: **absent** (no ns/CRDs/SC/app). Phase 1 via PR #354. Sign-off pending                                                        |
| `observability/kube-prometheus-stack`                          | Prometheus 30Gi → `longhorn-backup` (D8)          | 1 today; HA Phase 5                                                                    | Prometheus: off-node backup, RPO TBD                        | Grafana in protected set of 8                                                           | Observed: 30Gi on `g6-1`; no etcd scrape/alerts. Sign-off pending                                                                      |
| `observability/loki`                                           | `longhorn-backup` (D8)                            | SingleBinary 1×, `replication_factor: 1`                                               | Off-node backup, RPO TBD; HA Phase 5                        | —                                                                                       | Observed: 10Gi on `g6-1`. Sign-off pending                                                                                             |
| `observability/alloy`                                          | —                                                 | DS (keep)                                                                              | n/a                                                         | —                                                                                       | Observed: running. Sign-off pending                                                                                                    |
| `tailscale/tailscale`                                          | —                                                 | Operator 1 + 5 proxy StatefulSets                                                      | n/a                                                         | Private ingress paths                                                                   | Observed: privileged containers (Radar audit) — accepted-risk decision needed. Sign-off pending                                        |
| `paseo`, `hermes-agent`, `cilium-secrets`, `oauth-pages`       | — (empty namespaces)                              | 0                                                                                      | Released PVs hold old data until operator confirms disposal | —                                                                                       | Observed: 0 pods/workloads/PVCs. Cleanup decision pending                                                                              |
| `security` (orphan)                                            | Retain until Authentik-new-DB confirmed           | 0                                                                                      | Old Authentik PG data — do not delete yet                   | —                                                                                       | Observed: Bound 8Gi claim only, 290d. Sign-off pending                                                                                 |

## Phase 0 remaining gate items (not done by this inspection)

1. **etcd snapshot to NAS (step 3)** — not taken. `talosctl etcd snapshot` writes to the
   operator host; copying to `192.168.1.3:/media/nas` needs NAS credentials/mount and a
   verified restore path. Do this (or record why the Talos-generated config + `talsecret`
   recovery is sufficient) before Phase 1 touches Talos extensions.
2. **`iperf3` / `fio` / image-pull / etcd-fsync baselines (steps 5–6)** — blocked as above;
   needed before Phase 3 backup cadence and before claiming 2.5 GbE end-to-end.
3. **Docs-only stale-table PR (step 4)** — separate PR: hardware tables (README,
   `docs/index.md`), LAN IP table (`.149`, `.154`, `.179` — all now live), and obsolete
   explicit-Pomerium-tunnel-rule text in `docs/ARCHITECTURE.md` / `docs/APP-ACCESS.md`.
   Note the live dual-path finding above: Pomerium text is not yet fully obsolete.
4. **Rebase** `home-ops-ha-phase0` (and PR #379) onto current `main`; re-verify rows citing
   Authentik/`security` state after rebase.
5. **Validation gate:** `task lint` clean ×2 and `task dev:validate` (real `age.key`) passed
   on this branch pre-rebase (`2026-12-19`); re-run both plus `task dev:validate:ci` after
   the rebase in item 4 and record results in the PR body.
6. **Operator sign-off** on every decision row above, plus easy decisions D4 (Spegel) and
   D7 (keep 1Password Connect single) flagged in the plan handoff. D10 (etcd metrics
   scrape) is needed before Phase 2.

**Rollback:** none — read-only inspection plus docs.

## Phase 6 validation & D2 revisit (2026-12-20)

Executed after Phases 0-5 (see PRs #385-#409, #411, #413+):

- **Chaos drain drill** (`kubectl drain hp-elitedesk-800-g6-3`, 03:24:26Z): drain completed in \<1m. The only friction was Longhorn instance-manager PDB (`minAvailable: 1`) retrying evictions until sibling instance managers rescheduled. Authentik stayed Ready throughout (CNPG quorum), both CNPG clusters stayed `ready=3`, ingress/auth unchanged (t3code 302 throughout). Uncordoned 03:26:21Z; redis-ha, instance managers, and evicted workloads resettled within ~2-3m. No manual intervention beyond the expected PDB wait.
- **Backup/restore drills**: Herdr workspace backup (`manual-first-snap`, 681MB) restored to a scratch PVC from the SeaweedFS backupstore (1346 files verified); CNPG PITR restore from barman backup verified (`camply` scratch cluster: users/migrations matching). Authentik CNPG failover drill: primary pod deleted, quorum promotion in ~20s, Authentik stayed Ready.
- **D2 revisit (off-site copies): DEFER.** Local distributed backups (SeaweedFS backupstore on controller NVMe, RF2) plus Longhorn snapshots cover node/disk loss and logical deletion. Off-site S3/R2 replica remains a Phase 5+ option to revisit after a real incident or when the backupstore grows beyond comfortable on-node capacity; no second backup target is configured today. Recorded here so the deferral is explicit, not accidental.
- **Break-glass**: operator-local procedure documented in STORAGE-AND-BACKUPS.md (bootstrap admin password from 1Password + direct LAN/port-forward access to Authentik/CNPG when the public ingress path is down). The fail-closed remote-auth spec is unchanged.
- **Not done (gated)**: full etcd DR drill (`bootstrap:talos` → `bootstrap:apps`) — destructive, needs its own approved window; first snapshot is taken/verified/off-host as the prerequisite. Physical items (UPS, second switch, spare node, NIC bonding), second Cloudflare Tunnel, and second LAN DNS IP are hardware/router work outside Git.
