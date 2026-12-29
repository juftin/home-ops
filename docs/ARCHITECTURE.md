# Architecture

`home-ops` is an ArgoCD-first GitOps homelab running on Talos Linux.

______________________________________________________________________

## Control Plane

- **ArgoCD** is the only GitOps reconciler.
- `home-ops-root` (bootstrapped by Helmfile) points to `kubernetes/argocd`.
- `kubernetes/argocd/applicationset.yaml` generates one ArgoCD `Application` per workload under `kubernetes/workloads/<folder>/<app>`.
- The `apps` folder gives each app its own namespace; infrastructure folders use the folder name as their shared namespace. Sync waves are assigned by folder.
- Generated apps create their destination namespace automatically and use server-side apply so Kubernetes-assigned PVC bindings are preserved during sync.
- GitHub push webhooks reach `webhooks.${SECRET_DOMAIN}/argocd/api/webhook` through the public
  `envoy-external` Gateway and refresh existing Applications. Only exact-path POST requests are
  routed to `argocd-server`, with the path rewritten to `/api/webhook`; the UI is protected by
  Pomerium (`Admins` group). The bootstrap Helm release
  owns this route and an ExternalSecret sourcing `GITHUB_WEBHOOK_SECRET` from the `argocd`
  1Password item. See [webhook setup](ARGOCD-WEBHOOK-SETUP.md). ApplicationSet directory discovery
  continues to poll Git.
- Argo apps are scoped by three AppProjects:
  - `home-ops` for general namespaces with orphan monitoring enabled and targeted ignore rules.
  - `kube-system` for `kube-system` (plus `cilium-secrets`) with orphan warnings disabled to avoid control-plane noise.
  - `longhorn-system` for `longhorn-system` with orphan warnings disabled so dynamically managed Longhorn runtime objects do not trigger alerts.

______________________________________________________________________

## App Layout

```text
kubernetes/workloads/
├── apps/
│   ├── agentsview/
│   ├── camply/
│   ├── echo/
│   ├── agent-tools/
│   ├── herdr/
│   ├── lunchmoney/
│   ├── ntfy/
│   ├── openclaw/
│   ├── radar/
│   ├── rex/
│   ├── t3code/
│   └── workspace/
├── auth/authentik/              # includes staged CNPG cluster (see CNPG migration runbook)
├── cert-manager/cert-manager/
├── cnpg-system/cloudnativepg/   # CloudNativePG operator
├── external-secrets/<app>/
├── keda/keda/                    # event-driven autoscaling operator
├── kube-system/<app>/
├── longhorn-system/longhorn/
├── network/<app>/             # includes envoy-gateway, pomerium, cloudflare-tunnel, cloudflare-dns, k8s-gateway
├── observability/<app>/
├── spegel/spegel/               # peer-to-peer registry mirror
└── tailscale/tailscale/
```

Each app directory contains:

```text
├── kustomization.yaml   # static resources + helmCharts entries
├── values.yaml          # chart values
└── *.sops.yaml          # encrypted manifests/secrets (optional)
```

`kustomization.yaml` uses `helmCharts`; ArgoCD’s CMP plugin decrypts SOPS files and substitutes
`${SECRET_DOMAIN}` placeholders before apply.

______________________________________________________________________

## Application Namespaces

Each application under `kubernetes/workloads/apps/` runs in a namespace matching its app name:

| Namespace       | App             |
| --------------- | --------------- |
| `agents`        | `agents`        |
| `agentsview`    | `agentsview`    |
| `camply`        | `camply`        |
| `camply-dev`    | `camply-dev`    |
| `echo`          | `echo`          |
| `herdr`         | `herdr`         |
| `homeassistant` | `homeassistant` |
| `agent-tools`   | `agent-tools`   |
| `lunchmoney`    | `lunchmoney`    |
| `ntfy`          | `ntfy`          |
| `openclaw`      | `openclaw`      |
| `radar`         | `radar`         |
| `rex`           | `rex`           |
| `t3code`        | `t3code`        |
| `workspace`     | `workspace`     |

Authentik is deployed from `kubernetes/workloads/auth/authentik/` into the `authentik` namespace.

Spegel runs from `kubernetes/workloads/spegel/spegel/` in the PSA-privileged `spegel` namespace; its DaemonSet serves already-pulled image layers from peers so pod restarts do not depend on upstream registries. `registryFilters` excludes `latest` tags from peer tag resolution, so mutable tags are resolved against the upstream registry instead of being pinned to the first digest cached in the cluster.

KEDA runs in the `keda` namespace and provides event-driven autoscaling for workloads that
explicitly define a `ScaledObject` or `ScaledJob`. Installing the operator alone does not scale
existing workloads. Two replicas of each KEDA component use node anti-affinity and disruption
budgets; the operator uses leader election, so failover can briefly interrupt scaling. Define scaling policies alongside their workloads, avoid managing the same
target with another HPA, and configure ArgoCD to ignore the target's replica count when it is
managed by an autoscaler. The existing metrics-server continues to provide resource metrics.
After deployment, check `kubectl -n keda get deployments` and
`kubectl get apiservice v1beta1.external.metrics.k8s.io` before enabling a scaling policy.
See the [KEDA documentation](https://keda.sh/docs/2.21/) for supported triggers and policies.

Agent tools distributes installer ConfigMaps to the agent namespaces.

Camply keeps its frontend, API, workers, database, cache, and Prometheus in `camply`.
The development deployment has its own stack and data in `camply-dev` and serves
`camply.juftin.dev` through `envoy-external`.
Shared Gateways (`envoy-external`, `envoy-internal`) stay in `network`; Pomerium runs in `pomerium`
(deployed via `kubernetes/workloads/network/pomerium/`) and enforces Google SSO and `Admins`/`Users`
authorization across protected `Ingress` routes.
Cloudflare's public wildcard DNS record is declared by `cloudflare-dns/public-wildcard`.
The `network/error-pages` app serves the retro terminal page with an HTTP 404 for unmatched browser
navigations on the public HTTPS listener.
Tailscale configuration (`tailscale-config`) is distributed to `lunchmoney` and `t3code` (while `ntfy` and `agentsview` also expose Tailscale Ingress/Service endpoints and `rex` runs an embedded Tailscale node). The built-in `default` namespace has no repository-managed apps.

Home Assistant keeps its configuration and recorder database on a node-local PVC. Its HTTPS
Ingress is served by the Tailscale operator and Cilium restricts backend access to its proxy.
See [Home Assistant setup](HOME-ASSISTANT-SETUP.md).

______________________________________________________________________

## Bootstrap

`bootstrap/helmfile.d/01-apps.yaml` installs foundational components in order:

1. `cilium`
2. `coredns`
3. `cert-manager`
4. `argocd`

ArgoCD then continuously reconciles all apps from Git.

______________________________________________________________________

## Validation and CI

- Local gate: `task lint` then `task dev:validate`
- Every PR runs **Repository Quality** (`.github/workflows/quality.yaml`): pre-commit formatting
  and syntax checks, Actionlint for workflows, and ShellCheck warnings/errors for shell scripts.
- PR gate: GitHub Actions **ArgoCD Render Validation** workflow (`.github/workflows/argocd-validate.yaml`)
  runs `task dev:validate:ci` with placeholder secrets and `example.com`, including for fork PRs.
  No cluster credentials or age key are supplied to GitHub Actions.
  Placeholder rendering cannot verify decryption or the contents of encrypted policies.
  ArgoCD continues to decrypt with the real age key.
- Render validation also runs strict Kubeconform checks on built-in Kubernetes resources against
  `talos/talenv.yaml`'s Kubernetes version. Custom resources and CRD definitions are excluded;
  missing schemas for other built-in resources fail validation.

______________________________________________________________________

## Security

- Secrets in Git are SOPS-encrypted with age.
- ArgoCD repo-server mounts `sops-age` and decrypts during render.
- New app secrets should prefer External Secrets Operator + 1Password over new committed SOPS files.

## Coding Agents

| Namespace     | App           | Role                                                         |
| ------------- | ------------- | ------------------------------------------------------------ |
| `openclaw`    | `openclaw`    | Personal AI assistant gateway and Control UI                 |
| `herdr`       | `herdr`       | Persistent agent terminals and browser/phone web UI          |
| `rex`         | `rex`         | Persistent Linux terminal sessions for native Rex clients    |
| `t3code`      | `t3code`      | T3 Code coding-agent control plane and bundled web UI        |
| `agent-tools` | `agent-tools` | Shared agent installer for OpenClaw, Herdr, Rex, and T3 Code |

The `agent-tools` app generates ConfigMaps from `install-agents.sh` in the
`openclaw`, `herdr`, `rex`, and `t3code` namespaces. Each app uses a custom GHCR image
built from `docker/` (`ghcr.io/juftin/home-ops/{openclaw,herdr,rex,t3code}`) with Codex, OpenCode,
Claude Code, Antigravity, GitHub CLI, uv, Spec Kit, and app-specific runtimes baked into
`/opt/agent-tools/bin` and `/opt/<app>` at build time. The lightweight `install-agents` init
container syncs agent configurations from `jufty-bot/dotfiles` (or `juftin/dotfiles` for Rex) into
each app's persistent `$HOME` PVC and verifies the baked-in CLIs. The app containers include
`/opt/agent-tools/bin` and `$HOME/.local/bin` in `PATH`. Reloader restarts consumers when the shared
ConfigMap changes; credentials and state remain isolated on each app's own PVC. Because the
manifests track `:latest` with `pullPolicy: Always`, run `kubectl rollout restart` after image
rebuilds if pods need to pick up new layers immediately.

OpenClaw is served at `openclaw.${SECRET_DOMAIN}` through Cloudflare Tunnel and Pomerium
(`Admins` group). Its HTTP and WebSocket gateway share port 18789; OpenClaw token authentication and
browser device pairing remain enabled behind SSO. A node-local PVC persists `/home/node`,
including configuration, provider credentials, sessions, and workspaces. One non-root replica
uses `Recreate` with the custom `ghcr.io/juftin/home-ops/openclaw` image (which bakes in the coding
CLIs and `gh`). A first-run init container seeds the gateway configuration without overwriting
subsequent onboarding changes, and the shared `agent-tools` init container syncs dotfiles before
the gateway starts. See [OpenClaw setup](OPENCLAW-SETUP.md).

Herdr is served at `herdr.${SECRET_DOMAIN}` through Cloudflare Tunnel and Pomerium
(`Admins` group). One container supervises the headless Herdr server and Ovis from the custom
`ghcr.io/juftin/home-ops/herdr` image, which bakes in Node, Bun, pinned Herdr and Ovis builds, and
the shared coding CLIs. Ovis listens on port 7317 and connects to Herdr over a Unix socket. A
lightweight init container syncs dotfiles into `/home/herdr`. Node-local PVCs persist `/home/herdr`
(layout, transcripts, credentials, and Ovis device/push state) and `/workspace` (repositories and
worktrees). A single non-root replica uses `Recreate`; either process exiting restarts the pair.
The UI additionally requires a token from the `herdr` 1Password item. Its HTTP health probe checks
the Herdr socket as well as the web server. See [Herdr setup](HERDR-SETUP.md).

T3 Code is served at `t3code.${SECRET_DOMAIN}` through Cloudflare Tunnel and Pomerium (`Admins`
group) and privately via Tailscale at `https://t3code.<tailnet-DNS-suffix>`. The custom
`ghcr.io/juftin/home-ops/t3code` image (built on `node:24.22.1-bookworm`) bakes in the pinned
official `pingdotgg/t3code` release at `/opt/t3code`, Chromium's shared libraries and fonts for
T3's headless preview browser, and the shared coding CLIs. The app container runs `t3 serve` on
port 3773 with `T3CODE_SERVER_BROWSER_SANDBOX=0`, telemetry disabled, and pairing-based session
authentication (with startup pairing tokens redacted from container logs). Node-local PVCs persist
`/home/node` (SQLite database, pairing state, default managed worktrees, credentials, and dotfiles)
and `/workspace` (repositories and optional configured worktrees). A single non-root replica uses
`Recreate`, and the shared `agent-tools` init container syncs dotfiles before startup. See
[T3 Code setup](T3CODE-SETUP.md).

Rex runs one non-root personal server from the custom `ghcr.io/juftin/home-ops/rex` image (built on
`node:24.22.1-trixie` with the pinned Rex package, Zsh, Starship, Zoxide, fzf, and the shared
coding CLIs baked in) with a Unix socket and its embedded Tailscale listener. A node-local PVC
persists `/home/node`, including Rex session state, the enrolled Tailscale identity, and dotfiles.
New terminals use `/usr/bin/zsh`. The workload denies pod ingress and reaches tailnet clients
through Tailscale's outbound HTTPS relays. Renovate tracks the stable Rex package. See
[Rex setup](REX-SETUP.md).

### Agent isolation

Each agent has its own pod and PVCs. All app and init containers run as non-root, drop all Linux
capabilities, disable privilege escalation, and use RuntimeDefault seccomp. Container filesystems
remain writable wherever the app user has permission, so agents can install tools and run builds.
Install tools under the persistent home/data volumes to retain them across
pod recreation; changes in the container image filesystem are ephemeral. System package installation
with root privileges is unavailable; bake system dependencies into an image when needed.
No Kubernetes token,
host directories, container-runtime sockets, or host namespaces are exposed.

App-local CiliumNetworkPolicies default-deny ingress and egress. Ingress permits
`pomerium-proxy` pods in `pomerium` on each app's service ports. T3 Code also permits
the shared Tailscale ingress proxies, and T3 Code and OpenClaw permit the Workspace proxy.
Egress permits CoreDNS on TCP/UDP 53 and public HTTP/HTTPS/SSH on TCP 80/443/22. Other cluster
services (including the other agents), Kubernetes API, nodes, LAN, tailnet, and metadata addresses
are blocked, with explicit exceptions for DNS and OpenClaw accessing only the Lunch Money
application on TCP 8000 (`http://lunchmoney-app.lunchmoney.svc.cluster.local:8000`). Its PostgreSQL,
Valkey, and scheduler pods remain inaccessible to OpenClaw. Herdr and T3 Code have
no Lunch Money exception. Existing stateful connections can
receive replies; the ingress exception does not authorize agent-initiated connections to proxies.
See [Cilium policy semantics](https://docs.cilium.io/en/stable/security/policy/layer3/).

These are shared-kernel containers, not a guarantee against kernel exploits. Stronger isolation
requires a separately provisioned sandbox runtime or dedicated VMs/nodes. The `agents` namespace
provides that tier for untrusted autonomous workloads using Kata Containers Cloud Hypervisor
microVMs (`RuntimeClass` `kata`), DinD sidecars on dedicated `longhorn-agent-dind` block storage,
`$HOME` on `longhorn-backup`, Cilium default-deny policies, and private Tailscale access; see
[Agent Sandboxes Setup](AGENT-SANDBOX-SETUP.md). Public Internet access
still allows external services and publicly exposed homelab URLs, subject to their authentication.
Do not place cluster credentials in agent workspaces; mounted app/provider credentials remain
accessible to that app's tools. Node-local PVCs are mounted by Kubernetes, without exposing their
host parent directories to the containers.

After branch deployment, verify every app starts, provider requests work, OAuth access works, and
T3 Code's Tailscale connection works. From each app container, verify DNS and public HTTPS succeed;
connections to `kubernetes.default.svc:443`, another agent's service, a node IP, a LAN IP, and
`169.254.169.254:80` must fail. Test both service and direct pod addresses. Inspect pod security
contexts and Cilium policy verdicts; rendering alone cannot prove runtime enforcement. Always
finish branch testing with `task dev:stop`.

## Private Network Access

| Namespace    | App          | Role                                                                      |
| ------------ | ------------ | ------------------------------------------------------------------------- |
| `tailscale`  | `tailscale`  | Kubernetes operator and private HTTPS proxy pods                          |
| `lunchmoney` | `lunchmoney` | Lunch Money MCP server, dashboard, PostgreSQL, Valkey, and sync scheduler |

The Tailscale operator exposes T3 Code through a private `Ingress` at
`https://t3code.<tailnet-DNS-suffix>`, forwarding directly to `t3code:3773`.
It also exposes Lunch Money through a private `Ingress` at `https://lunchmoney.<tailnet-DNS-suffix>`,
forwarding to the `lunchmoney:8000` service. Internally on the LAN, Lunch Money is served at
`lunchmoney.${SECRET_DOMAIN}` via the `envoy-internal` Gateway.
Proxies use the shared `tag:k8s`; the documented tailnet policy allows all ports and protocols
between tailnet devices, and T3 Code still requires its bearer token.
This route avoids browser OAuth redirects for native clients; the public hostname retains admin
Google SSO. The HTTPS Ingresses share a two-replica userspace ProxyGroup with one proxy per node.
Operator OAuth
credentials and the DNS suffix come from the `tailscale` 1Password item through External Secrets.
A Tailscale-owned `ClusterExternalSecret` distributes the DNS suffix as `tailscale-config` to
consumer namespaces; OAuth credentials stay in `tailscale`. Each consumer app owns only its Ingress and
the environment reference to the shared configuration.
No Funnel or Kubernetes API proxy is enabled. See [Tailscale setup](TAILSCALE-SETUP.md).

Accepted Radar audit exceptions: the operator-generated `ts-agentsview-db` sidecar runs privileged
(kernel TUN mode, plus its `sysctler` init container) because PostgreSQL is exposed over the tailnet
as a TCP Service — Tailscale Ingress proxies are HTTP-only, so this cannot use the userspace mode the
Ingress sidecars use. Likewise, `prometheus-node-exporter` keeps `hostPID`/`hostNetwork` for process
metrics, per upstream `victoria-metrics-k8s-stack` design. First-party and `camply-web` images intentionally
track `:latest` with `pullPolicy: Always`.

## Notifications

| Namespace | App    | Role                                                    |
| --------- | ------ | ------------------------------------------------------- |
| `ntfy`    | `ntfy` | Self-hosted pub-sub push notifications (web, apps, API) |

ntfy is served at `ntfy.camply.rocks` through Cloudflare Tunnel and the public `envoy-external`
Gateway. No application authentication is configured. The public HTTPRoute allowlists subscription,
web UI, and attachment reads; all write endpoints are excluded, including GET publish/clear/delete
aliases. Publishing is available without credentials over the ClusterIP Service
`ntfy.ntfy.svc.cluster.local:8080` and the private Tailscale Ingress at
`https://ntfy.<tailnet-DNS-suffix>`. Tailnet access follows the existing Tailscale ACLs; Funnel is
not enabled. An ingress NetworkPolicy limits backend access to cluster pods (including Envoy and
Tailscale proxies), with metrics restricted to observability pods.
A single non-root replica uses `Recreate` with a node-local PVC at `/var/lib/ntfy` for the SQLite
message cache and attachments. Poll requests (message IDs only) are forwarded to `ntfy.sh` for
iOS instant notifications. Prometheus scrapes metrics from a dedicated port that the HTTPRoute
does not expose. See [ntfy setup](NTFY-SETUP.md).

## App Access

Public and LAN-only workloads configure HTTPRoutes and Tailscale Ingresses in their own
`values.yaml`, using chart-native resources (such as `camply-web` or `app-template`).
Public apps use `envoy-external` and internal LAN apps use `envoy-internal`. OAuth-protected apps
(`agentsview`, `herdr`, `openclaw`, `radar`, `t3code`, `workspace`, `argocd`, and `grafana`) are fronted
by Pomerium `Ingress` objects in `kubernetes/workloads/network/pomerium/ingresses.yaml` (with
policies injected from SOPS-encrypted `groups.sops.yaml`) and
explicit Cloudflare Tunnel rules pointing to `pomerium-proxy.pomerium.svc.cluster.local:443`.
See [App access](APP-ACCESS.md).

Workspace runs Muximux at `workspace.${SECRET_DOMAIN}` for the `Admins` group. It loads its app
list from Git and proxies aliased paths to the T3 Code, AgentsView, Argo CD, Radar, and OpenClaw Services.
The Rex tile opens the connection guide for the native client. Cilium permits Pomerium ingress
and limits Workspace egress to the proxied application ports and cluster DNS.
See [Workspace setup](WORKSPACE-SETUP.md).

## Agent Session Archive

AgentsView runs in `agentsview` behind admin Google SSO and bearer authentication.
Its dashboard reads shared PostgreSQL, persisted on a 10Gi node-local PVC.
Herdr, OpenClaw, and T3 Code run read-only source collectors with their own
persistent SQLite archives and push incremental updates to the database. Local
computers and LAN devices run the same collector CLI and connect through the
Tailscale-only PostgreSQL Service. The database has no public Gateway route.
ExternalSecrets distribute credentials from the `agentsview` 1Password item.
Collectors share a trusted personal database credential; source filtering occurs
on each device. See [AgentsView setup](AGENTSVIEW-SETUP.md) for enrollment,
source paths, storage, access controls, and verification.
