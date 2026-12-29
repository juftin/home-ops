# Isolated agent sandboxes implementation plan

## Corrections to the source proposal (verified against this repo)

| Proposal                                                                     | This repo                                                                                                                                                                                                                                                        |
| ---------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `infra/agent-sandbox-platform/`, `apps/agents/<name>/` with `ApplicationSet` | The existing `ApplicationSet` discovers `kubernetes/workloads/<folder>/<app>`; namespace = app name under `apps/`, folder name elsewhere. No second ApplicationSet needed.                                                                                       |
| Cilium needs `bpf.datapathMode: veth` and `socketLB.hostNamespaceOnly: true` | `veth` is the chart default and `hostNamespaceOnly: true` is already set in `kube-system/cilium/values.yaml`. Pin `veth` explicitly only as a guard. No functional change needed.                                                                                |
| Kata uses Cloud Hypervisor; handler `kata`                                   | Confirmed for `siderolabs/kata-containers` 3.32.0 on Talos v1.13.14 (`10-kata-containers.part`: handler `kata`, config `configuration.toml` = CLH). A `kata-qemu` handler also exists.                                                                           |
| New Talos schematic with `siderolabs/kata-containers`                        | Current schematic `613e1592b2da41ae5e265e8789429f22e121aab91cb4deb6bc3c0b6262961245` includes `siderolabs/iscsi-tools` and `siderolabs/util-linux-tools` for Longhorn. The new schematic **must keep both** alongside `siderolabs/kata-containers`.              |
| Envoy pods in `envoy-gateway-system`                                         | Envoy Gateway runs in `GatewayNamespace` mode: data-plane pods live in the Gateway's own namespace. Policy `fromEndpoints` must target that namespace and the `gateway.envoyproxy.io/owning-gateway-name` label.                                                 |
| Tailscale proxy labels `tailscale.com/managed: "true"`                       | Existing policies select proxies via `tailscale.com/parent-resource`, `-ns`, `-type` in namespace `tailscale` (e.g., `ingress-proxies` `ProxyGroup` for shared HTTPS Ingresses). Use those labels.                                                               |
| Allow-list with `toCIDRSet except`                                           | Existing agents use `toEntities: [world]` plus `egressDeny` for `host`, `remote-node`, `kube-apiserver`, and private CIDRs. Reuse that pattern (deny wins), which also blocks node IPs that `except` alone might miss.                                           |
| `docker-data` as disk `emptyDir`                                             | **Decided: block storage.** Docker's `overlay2` fails on Kata's virtiofs-backed `emptyDir` and falls back to `vfs`. Use a Longhorn `StorageClass` (`numberOfReplicas: "1"`, `dataLocality: strict-local`, `fsType: ext4`, matching `longhorn-cnpg-local`).       |
| `Deployment` + tailnet tags `tag:agent-gateway`, `tag:k8s-agent`             | Current tailnet policy defines `tag:k8s-operator`/`tag:k8s`, `autoApprovers.services`, and an allow-all grant. Adding dedicated tags only isolates traffic if the grant is narrowed; this lives outside Git and must be documented in `docs/TAILSCALE-SETUP.md`. |

## Layout

```text
talos/                         # schematic with siderolabs/kata-containers, node label, upgrade
kubernetes/workloads/
├── kube-system/cilium/        # (optional) pin bpf.datapathMode: veth
└── apps/agents/               # NEW app → namespace `agents` (RuntimeClass, quota, policy, gateway, agents)
docker/agent-base/Dockerfile   # NEW shared base image (docker-cli, buildx, git, curl, jq)
docker/agent-<name>/Dockerfile # per-agent images FROM agent-base
```

Decision: keep one Argo CD Application, `apps/agents`, owning namespace `agents` and everything in it,
including the cluster-scoped `RuntimeClass` (the `home-ops` AppProject allows all cluster resources). Wave 3 (`apps`) runs after
Cilium (0), Envoy Gateway (2), and Tailscale (2), satisfying the dependency order. Cluster-wide
guardrails and individual agents split into separate Kustomize directories only if per-agent
Applications are wanted later (YAGNI for now).

## Approach

1. **Talos**: build a schematic containing `siderolabs/iscsi-tools`, `siderolabs/util-linux-tools`,
   and `siderolabs/kata-containers`, set it on all 3 nodes' `talosImageURL`, label nodes
   `node.kubernetes.io/kata-capable=true`, and roll nodes one at a time with `task talos:upgrade-node`.
   Verify `/dev/kvm` first. Document in `docs/TALOS.md` (and update `README.md` hardware count to 3).
2. **RuntimeClass `kata`**: `handler: kata`, `nodeSelector` on the label, and a `Pod` overhead so
   the scheduler accounts for the VM.
3. **Namespace `agents`** with `pod-security.kubernetes.io/enforce: privileged` (matching
   `longhorn-system` and `spegel`), a `ResourceQuota` (CPU, memory, storage, pods), and a
   `LimitRange` for defaults. Size against each 32 GB node (3-node cluster).
4. **CiliumNetworkPolicy** following `t3code/networkpolicy.yaml`: default-deny, ingress only from the
   sandbox Envoy proxy and the Tailscale proxies for `agents`, egress to CoreDNS + `world`,
   `egressDeny` for host/remote-node/kube-apiserver and private/CGNAT/link-local ranges, plus
   no pod-to-pod inside `agents`.
5. **Images**: `docker/agent-base` plus a sample `docker/agent-coder`; the existing
   `containers.yaml` workflow auto-discovers `docker/*/Dockerfile`.
6. **Workload**: hardened `StatefulSet` (or `Deployment` with PVCs) for
   `agent-coder`: `kata`, `automountServiceAccountToken: false`, `enableServiceLinks: false`,
   agent + `dind` sidecar, shared socket, a single `$HOME` PVC on `longhorn-backup` (`Prune=false`,
   daily S3 backups, work under `~/workspace`, mounted at the same path in both containers),
   and `/var/lib/docker` on a Longhorn single-replica `strict-local` ext4 PVC (no backups),
   with limits matching the quota.
7. **Tailscale exposure**: Option A: `EnvoyProxy` with `loadBalancerClass: tailscale`, referenced via
   `Gateway.spec.infrastructure.parametersRef` (leaves the shared `envoy` GatewayClass untouched),
   and an `HTTPRoute` per agent. Option B: per-agent `Service` with `loadBalancerClass: tailscale`.
   Start with A and keep B as documented opt-in. The tailnet DNS suffix comes from the existing
   `tailscale-config` secret (add `agents` to the `ClusterExternalSecret` selector if needed).
8. **Argo CD**: add `agents` to AppProject orphan ignore rules only if Argo warns (operator-created
   `ts-*` resources are already ignored).
9. **Docs**: `README.md` apps section, `docs/ARCHITECTURE.md` (namespaces table, agent isolation
   section), `docs/TAILSCALE-SETUP.md` (tags/ACLs), `docs/TALOS.md` (kata extension), and a new
   `docs/AGENT-SANDBOX-SETUP.md` with the acceptance checks.

## Decisions recorded

- **Cluster topology**: 3 control-plane nodes (`hp-elitedesk-800-g6-1/2/3`, all schedulable).
  `talos/talconfig.yaml` is authoritative (`README.md` still shows `Count: 1`).
- **Storage & backups**: Split storage on Longhorn (one `$HOME` PVC per agent, never shared):
  - `$HOME` (including `~/workspace`, dotfiles, auth tokens, history, and `~/.local/bin`) uses the
    existing `longhorn-backup` `StorageClass` with `argocd.argoproj.io/sync-options: Prune=false`
    (1 replica, `best-effort` locality, `backup-daily` at 02:30 UTC, retain 7 to in-cluster
    SeaweedFS S3). Mounted at the same path in both `agent` and `dind` so `docker` bind mounts
    for `~/workspace` match identically.
  - `/var/lib/docker` uses a dedicated single-replica `strict-local` ext4 Longhorn `StorageClass`
    with **no backups** (matching `longhorn-cnpg-local-sc.yaml`), so `overlay2` runs on real block
    storage without backing up rebuildable image layers.
- **Tailscale ACLs**: **Tightened (Option 2).** Define `tag:agent-gateway` and `tag:k8s-agent`
  owned by `tag:k8s-operator`, allow only `autogroup:admin` to connect *to* them on explicit ports,
  and exclude agent tags from initiating outbound tailnet connections. Document the exact JSON
  snippet in `docs/TAILSCALE-SETUP.md` (since ACLs live in the Tailscale admin console).
- **Pod Security Admission**: Label `agents` with `pod-security.kubernetes.io/enforce: privileged`
  (matches `longhorn-system` and `spegel`, and keeps the namespace compatible if PSA is re-enabled).
- **Image tags**: **Hybrid.** Pin upstream `docker:27-dind` (Renovate-tracked version/digest) and
  track custom `ghcr.io/juftin/home-ops/agent-*` images with `:latest` + `pullPolicy: Always`
  (matching `t3code`, `herdr`, `openclaw`, and `rex`).
- **Hypervisor handler**: **`kata` (Cloud Hypervisor)** for the smaller Rust attack surface and
  lower per-VM memory overhead on 32 GB nodes. Keep `kata-qemu` documented as a 1-line
  `RuntimeClass` fallback if live DinD + Longhorn testing hits a quirk.

## Remaining operational checks

- **Live smoke check**: verify `kata` (CLH) runs `docker:27-dind` with Longhorn block storage
  cleanly during acceptance testing (fall back to `kata-qemu` only if needed).
- **Rollout window**: the Talos upgrade reboots all 3 nodes sequentially (they host all workloads,
  etcd, and Longhorn replicas). Schedule a rolling window.

## Constitution check

GitOps (I, II): all declarative, Talos change via talhelper. Modular (IV): sandbox app independently
removable. Security (VIII): default-deny network, no SA token, quota. Testing (IX): `task lint`,
`task dev:validate:ci`, plus live acceptance checks (rendering cannot prove enforcement).
