# Architecture

`home-ops` is an ArgoCD-managed bare-metal Kubernetes cluster running on three control-plane Talos
Linux nodes (`hp-elitedesk-800-g6-{1,2,3}`). All nodes are schedulable, run with persistent NVMe
storage under `/var/mnt/storage`, and participate in etcd quorum and Longhorn replication.

## Control Plane & GitOps

- **ArgoCD** is the sole GitOps reconciler, running in HA mode (`server` 2–3 HPA, `repoServer` 2
  with SOPS/CMP sidecar, `applicationSet` 2, `controller` 1, `system-cluster-critical`, PDBs
  `minAvailable: 1`).
- `home-ops-root` (bootstrapped via Helmfile with automated prune and self-heal) reconciles
  [`kubernetes/argocd/`](https://github.com/juftin/home-ops/blob/main/kubernetes/argocd/).
- [`applicationset.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/argocd/applicationset.yaml)
  generates one `Application` per directory under `kubernetes/workloads/<folder>/<app>/` with
  `ServerSideApply=true`, `CreateNamespace=true`, and `RespectIgnoreDifferences=true`. It ignores
  PVC `/spec/volumeName`, default `HTTPRoute` catch-all matches, and Longhorn CRD webhook fields.
- Three AppProjects scope reconciliation:
  - `home-ops`: general namespaces with orphan monitoring and targeted ignore rules.
  - `kube-system`: `kube-system` and `cilium-secrets` (orphan warnings disabled).
  - `longhorn-system`: `longhorn-system` (orphan warnings disabled).
- GitHub push webhooks hit `POST https://webhooks.${SECRET_DOMAIN}/argocd/api/webhook` on
  `envoy-external`, rewriting to `argocd-server:80/api/webhook` to refresh existing Applications.
  See [ArgoCD Webhooks](ARGOCD-WEBHOOK-SETUP.md). ApplicationSet directory discovery polls Git.

### Sync Waves

| Wave | Folders                                                             | Purpose                                                                      |
| ---- | ------------------------------------------------------------------- | ---------------------------------------------------------------------------- |
| `0`  | `kube-system`, `longhorn-system`                                    | Cilium, CoreDNS, Longhorn, SeaweedFS, local-path, Reloader, VolSync          |
| `1`  | `cnpg-system`, `cert-manager`, `external-secrets`, `spegel`, `keda` | CloudNativePG, TLS issuers, 1Password ESO, registry mirror, autoscaling      |
| `2`  | `network`, `tailscale`                                              | Envoy Gateway, cloudflared, ExternalDNS, k8s-gateway, error-pages, Tailscale |
| `3`  | `auth`, `apps`                                                      | Authentik and user-facing apps (one namespace per directory)                 |
| `4`  | `observability`                                                     | VictoriaMetrics, VictoriaLogs, `vlagent`, Alertmanager, Grafana              |

## Repository Layout

```text
docker/                          # Custom multi-arch GHCR images & shared agent tools
├── agent-tools/                 # Shared mise.toml + build-time CLI installer
└── {herdr,openclaw,rex,t3code}/ # App-specific Dockerfiles
kubernetes/
├── argocd/                      # ApplicationSet and AppProjects
├── components/sops/             # Shared SOPS cluster secrets component
└── workloads/
    ├── apps/                    # One namespace per app
    ├── auth/authentik/          # Authentik SSO + embedded proxy + CNPG cluster
    ├── cert-manager/cert-manager/
    ├── cnpg-system/cloudnativepg/
    ├── external-secrets/        # ESO + 1Password Connect
    ├── keda/keda/
    ├── kube-system/             # cilium, coredns, local-path, metrics-server, reloader, snapshot-controller, volsync
    ├── longhorn-system/         # longhorn, seaweedfs-backupstore
    ├── network/                 # cloudflare-dns, cloudflare-tunnel, envoy-gateway, error-pages, k8s-gateway
    ├── observability/           # prometheus-operator-crds, victoria-logs, victoria-logs-collector, victoria-metrics-k8s-stack
    ├── spegel/spegel/
    └── tailscale/tailscale/
```

Each app directory contains `kustomization.yaml` (static manifests plus `helmCharts`),
`values.yaml`, and optional `*.sops.yaml` secrets. ArgoCD's CMP sidecar decrypts `*.sops.yaml`,
substitutes `${SECRET_DOMAIN}`, and runs `kustomize build --enable-helm`.

## Workload Map & HA Posture

Apps under `kubernetes/workloads/apps/` run in a namespace matching the directory name. Infrastructure
runs in its folder namespace (except `auth/authentik` -> `authentik`). The `default` namespace has no
managed workloads.

| Namespace / App                | Replicas / Strategy                   | Storage Tier                                               | Access / Guide                                                               |
| ------------------------------ | ------------------------------------- | ---------------------------------------------------------- | ---------------------------------------------------------------------------- |
| `agentsview`                   | 1× `Recreate` (app + DB)              | `longhorn` (1Gi + 10Gi)                                    | Authentik admin + Tailscale DB ([guide](AGENTSVIEW-SETUP.md))                |
| `camply`                       | Frontend/API/Worker 2× + PDB; Beat 1× | CNPG 3× `longhorn-cnpg-local` (10Gi); Valkey/VM `longhorn` | Public `camply.rocks` ([guide](CAMPLY-SETUP.md))                             |
| `camply-dev`                   | 1× each                               | `longhorn` (5Gi PG, 1Gi Valkey, 2Gi VM)                    | Public `camply.juftin.dev` ([guide](CAMPLY-SETUP.md#development-deployment)) |
| `echo`                         | 1× `RollingUpdate`                    | Stateless                                                  | Public `echo.${SECRET_DOMAIN}`                                               |
| `herdr`                        | 1× `Recreate`                         | `longhorn` (10Gi + 2Gi), `longhorn-backup` (20Gi)          | Authentik admin ([guide](HERDR-SETUP.md))                                    |
| `homeassistant`                | 1× `Recreate`                         | `longhorn` (20Gi)                                          | Tailscale ([guide](HOME-ASSISTANT-SETUP.md))                                 |
| `agent-tools`                  | ConfigMaps only                       | None                                                       | Distributes `install-agents.sh` to agent namespaces                          |
| `lunchmoney`                   | 1× each (4 controllers)               | `longhorn` (5Gi PG, 1Gi Valkey)                            | LAN + Tailscale ([guide](LUNCHMONEY-SETUP.md))                               |
| `ntfy`                         | 1× `Recreate`                         | `longhorn` (10Gi)                                          | Public read-only + Tailscale ([guide](NTFY-SETUP.md))                        |
| `openclaw`                     | 1× `Recreate`                         | `longhorn` (20Gi + 2Gi)                                    | Authentik admin ([guide](OPENCLAW-SETUP.md))                                 |
| `radar`                        | 1× `Recreate`                         | `longhorn` (1Gi SQLite)                                    | Authentik admin + MCP ([guide](RADAR-SETUP.md))                              |
| `rex`                          | 1× `Recreate`                         | `longhorn` (20Gi)                                          | Embedded Tailscale ([guide](REX-SETUP.md))                                   |
| `t3code`                       | 1× `Recreate`                         | `longhorn` (80Gi + 2Gi), `longhorn-backup` (20Gi)          | Authentik admin + Tailscale ([guide](T3CODE-SETUP.md))                       |
| `workspace`                    | 1× `RollingUpdate`                    | Stateless                                                  | Authentik admin ([guide](WORKSPACE-SETUP.md))                                |
| `authentik` (`auth/authentik`) | Server 2× + PDB; Worker 1×            | CNPG 3× `longhorn-cnpg-local` (8Gi)                        | `auth.` + 9 protected hosts ([guide](AUTHENTICATION.md))                     |

Stateless platform controllers run multi-replica with PDBs and hostname spread where supported:
`coredns`, `cilium-operator`, `hubble-relay`, `reloader`, `longhorn-ui`, `cloudnativepg`,
`cloudflare-tunnel`, `envoy-external`/`envoy-internal` data planes, `k8s-gateway`, `keda`
(operator, metrics server, webhooks), `tailscale` `ingress-proxies`, `authentik-server`, and
ArgoCD (`server`, `repoServer`, `applicationSet`).

Single-writer and SQLite apps (`agentsview`, `herdr`, `homeassistant`, `ntfy`, `openclaw`, `radar`,
`rex`, `t3code`) deliberately stay at **1 replica with `Recreate`**. Longhorn replication lets them
reschedule onto a surviving node on node loss; it never enables active-active writers. 1Password
Connect also runs 1 replica because ESO caches synced Secrets.

## Platform Services

- **Spegel** (`kubernetes/workloads/spegel/spegel/`): PSA-privileged DaemonSet mirroring already-pulled
  image layers peer-to-peer so pod restarts survive upstream registry outages. Configured with
  `containerdRegistryConfigPath: /etc/cri/conf.d/hosts` for Talos and `registryFilters: [".*:latest$"]`
  so mutable `:latest` tags always resolve upstream.
- **KEDA** (`kubernetes/workloads/keda/keda/`): Event-driven autoscaling operator (2 replicas per
  component, required node anti-affinity, PDBs `minAvailable: 1`). Opt-in only via `ScaledObject` or
  `ScaledJob` alongside workloads; ignore autoscaled replica counts in ArgoCD when enabling one.
- **CloudNativePG** (`kubernetes/workloads/cnpg-system/cloudnativepg/`): 2-replica operator with PDB
  managing `authentik-cnpg` and `camply-cnpg`. See
  [Storage, Backups & DR](STORAGE-AND-BACKUPS.md#cloudnativepg-postgresql).
- **Error Pages** (`kubernetes/workloads/network/error-pages/`): Serves a retro terminal HTTP 404
  via Envoy `HTTPRouteFilter` for unmatched browser navigations on `envoy-external`.

## Coding Agents

Four coding-agent apps share a single build-time and init-time pattern:

| Namespace  | App        | Role                                               | Guide                         |
| ---------- | ---------- | -------------------------------------------------- | ----------------------------- |
| `openclaw` | `openclaw` | Personal AI assistant gateway and Control UI       | [OpenClaw](OPENCLAW-SETUP.md) |
| `herdr`    | `herdr`    | Persistent agent terminals and Ovis web UI         | [Herdr](HERDR-SETUP.md)       |
| `rex`      | `rex`      | Persistent Linux terminals for native Rex clients  | [Rex](REX-SETUP.md)           |
| `t3code`   | `t3code`   | T3 Code control plane, web UI, and preview browser | [T3 Code](T3CODE-SETUP.md)    |

- **Custom GHCR images**: Built multi-arch (`amd64`/`arm64`) from `docker/{openclaw,herdr,rex,t3code}/Dockerfile`
  by [`.github/workflows/containers.yaml`](https://github.com/juftin/home-ops/blob/main/.github/workflows/containers.yaml)
  on pushes to `docker/**` and weekly (Sunday 06:00 UTC, `--no-cache`). All four bake shared CLIs
  from [`docker/agent-tools/mise.toml`](https://github.com/juftin/home-ops/blob/main/docker/agent-tools/mise.toml)
  (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`, `node`, `python`, `bun`, `pnpm`,
  `task`, `fzf`, `starship`, `zoxide`, `zsh`) into `/opt/agent-tools/bin`.
- **Dotfiles sync**: `agent-tools` generates ConfigMaps containing
  [`install-agents.sh`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/agent-tools/install-agents.sh)
  in all four namespaces. At startup, the `install-agents` init container removes stale binaries
  under `$HOME/.local/bin`, syncs `jufty-bot/dotfiles` (or `juftin/dotfiles` for Rex) into the
  persistent home PVC, and verifies baked-in CLIs. Reloader restarts consumers on ConfigMap changes.
- **Image refreshes**: Manifests track `:latest` with `pullPolicy: Always`; run
  `kubectl rollout restart -n <ns> deployment/<app>` to pull newly published layers immediately.

### Agent Isolation

Each agent runs in its own namespace, pod, and PVCs as non-root UID/GID 1000 with `ALL` capabilities
dropped, `allowPrivilegeEscalation: false`, `RuntimeDefault` seccomp, no Kubernetes API token, and
no host mounts or container runtime sockets. Container filesystems stay writable for OpenClaw,
Herdr, and T3 Code so user tools can run builds (`rex` sets `readOnlyRootFilesystem: true`); persist
tools under `$HOME` or `/workspace`, because image filesystem changes are ephemeral.

App-local `CiliumNetworkPolicy` manifests default-deny ingress and egress:

- **Ingress**: Permits `authentik` server pods on each app's service port, plus `workspace` (T3 Code
  and OpenClaw) and Tailscale `ingress-proxies` (T3 Code). Rex denies all pod ingress.
- **Egress**: Permits CoreDNS (TCP/UDP 53) and public TCP 80/443/22. Blocks Kubernetes API, nodes,
  LAN, tailnet, metadata (`169.254.169.254`), and other agents. Explicit exceptions:
  - `herdr`, `openclaw`, `t3code` -> `agentsview-db:5432` (collector sidecars).
  - `openclaw` -> `lunchmoney-app.lunchmoney.svc.cluster.local:8000` (API/MCP only; DB and Valkey
    remain blocked).

These are shared-kernel containers, not VM sandboxes. Do not place cluster credentials in agent
workspaces. Verify isolation from inside an app pod by checking DNS/public HTTPS succeed while
`kubernetes.default.svc:443`, another agent's Service, a node/LAN IP, and `169.254.169.254:80` fail.

## Security & Accepted Audit Exceptions

- Secrets in Git are SOPS-encrypted with age; new app secrets use External Secrets Operator +
  1Password (see [Secrets Management](SECRETS.md)).
- Accepted cluster-audit findings:
  - The operator-generated `ts-agentsview-db` Tailscale TCP Service proxy runs privileged (kernel
    TUN mode) because Tailscale Ingress userspace proxies support HTTP only.
  - `prometheus-node-exporter` retains `hostPID`/`hostNetwork` per upstream chart design.
  - First-party and custom agent images intentionally track `:latest` with `pullPolicy: Always`.

## Validation & CI

- **Repository Quality** (`quality.yaml`): Runs `task lint` (pre-commit, `yamlfmt`, `mdformat`,
  Actionlint, ShellCheck) on every PR, skipping only `no-commit-to-branch`.
- **ArgoCD Render Validation** (`argocd-validate.yaml`): Runs `task dev:validate:test`,
  `task dev:agents:test`, and `task dev:validate:ci` (placeholder secrets + strict Kubeconform
  against `talos/talenv.yaml`'s Kubernetes version; CRDs and custom resources excluded). No age key
  or cluster credentials are passed to GitHub Actions; run `task dev:validate` locally for full
  SOPS decryption checks.
- **Documentation** (`docs.yaml`): Runs `task docs:build` and deploys `site/` to GitHub Pages.
- **Build Container Images** (`containers.yaml`): Builds and publishes multi-arch `docker/` images
  to GHCR on pushes to `main` and weekly schedules.
