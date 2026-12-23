<div align="center">

<img src="https://i.imgur.com/I48mUYX.png" align="center" width="220px"/>

### <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/2604_fe0f/512.gif" alt="☄️" width="16" height="16"> home-ops <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f680/512.gif" alt="🚀" width="16" height="16">

_... Homelab managed with Talos, ArgoCD, Renovate, and GitHub Actions_ <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f916/512.gif" alt="🤖" width="16" height="16">

</div>

<div align="center">

[![Discord](https://img.shields.io/discord/673534664354430999?label&logo=discord&logoColor=white&color=blue)](https://discord.gg/home-operations)
[![Talos](https://img.shields.io/badge/Talos-Linux-blue?logo=talos&logoColor=white)](https://talos.dev)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-Bare%20Metal-326CE5?logo=kubernetes&logoColor=white)](https://kubernetes.io)
[![ArgoCD](https://img.shields.io/badge/ArgoCD-GitOps-EF7B4D?logo=argo&logoColor=white)](https://argo-cd.readthedocs.io)
[![Renovate](https://img.shields.io/badge/Renovate-enabled-1A1F6C?logo=renovate&logoColor=white)](https://renovatebot.com)

</div>

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f4a1/512.gif" alt="💡" width="20" height="20"> Overview

Mono repository for a three-node bare-metal Kubernetes cluster managed via Infrastructure as Code
and GitOps with [Talos Linux](https://www.talos.dev/), [Kubernetes](https://kubernetes.io/),
[ArgoCD](https://argo-cd.readthedocs.io/), [Renovate](https://renovatebot.com/), and
[GitHub Actions](https://github.com/features/actions).

Full documentation is published at **[juftin.github.io/home-ops](https://juftin.github.io/home-ops/)**.

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f331/512.gif" alt="🌱" width="20" height="20"> Kubernetes

Nodes run [Talos Linux](https://www.talos.dev/) managed with
[talhelper](https://budimanjojo.github.io/talhelper/) ([Talos & Node Provisioning](docs/TALOS.md))
and bootstrapped with Helmfile ([Cluster Bootstrap](docs/BOOTSTRAP.md)).

### Core Components

- **Networking**: [Cilium](https://github.com/cilium/cilium) provides eBPF networking, Hubble
  observability, L2 LoadBalancer IPs, and `CiliumNetworkPolicy` isolation.
  [Envoy Gateway](https://github.com/envoyproxy/gateway) handles public (`envoy-external`) and LAN
  (`envoy-internal`) HTTP routing. [cloudflared](https://github.com/cloudflare/cloudflared) exposes
  public routes over a Cloudflare Tunnel,
  [ExternalDNS](https://github.com/kubernetes-sigs/external-dns) manages Cloudflare DNS,
  [k8s-gateway](https://github.com/k8s-gateway/k8s-gateway) serves split-horizon LAN DNS, and
  [Tailscale](https://tailscale.com/) provides private tailnet HTTPS access
  ([Tailscale setup](docs/TAILSCALE-SETUP.md)).
- **Identity & Security**: [Authentik](https://goauthentik.io/) fronts protected endpoints with
  Google SSO and admin/user authorization policies ([Authentication](docs/AUTHENTICATION.md)).
  [cert-manager](https://github.com/cert-manager/cert-manager) issues TLS certificates.
  [External Secrets Operator](https://github.com/external-secrets/external-secrets) syncs app
  secrets from [1Password](https://1password.com/), while [SOPS](https://github.com/getsops/sops)
  with [age](https://github.com/FiloSottile/age) encrypts bootstrap and shared secrets in Git.
- **Storage & Data Protection**: [Longhorn](https://longhorn.io/) provides the default 3-replica
  block storage class (`longhorn`), a backup-scheduled single-replica class (`longhorn-backup`),
  and a strict-local class (`longhorn-cnpg-local`). [SeaweedFS](https://github.com/seaweedfs/seaweedfs)
  runs an in-cluster S3 backupstore (replication factor 2).
  [CloudNativePG](https://cloudnative-pg.io/) manages 3-instance synchronous PostgreSQL clusters
  for Authentik and Camply with Barman Cloud WAL archiving.
  [local-path-provisioner](https://github.com/rancher/local-path-provisioner) remains available for
  scratch volumes, alongside [snapshot-controller](https://github.com/kubernetes-csi/external-snapshotter)
  and [VolSync](https://volsync.readthedocs.io/).
- **Observability**: [victoria-metrics-k8s-stack](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-metrics-k8s-stack)
  runs VMSingle (`50Gi`, 90d retention), VMAgent, VMAlert, Alertmanager (Slack), and Grafana.
  [victoria-logs-single](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-logs-single)
  stores pod logs (`20Gi`, 30d retention) shipped by
  [victoria-logs-collector](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-logs-collector)
  (`vlagent`). [prometheus-operator-crds](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-operator-crds),
  [metrics-server](https://github.com/kubernetes-sigs/metrics-server), and
  [Radar](https://github.com/skyhook-io/radar) complete the stack.
- **Automation & Operations**: [ArgoCD](https://argo-cd.readthedocs.io/) runs in HA mode with
  GitHub push webhooks ([webhook setup](docs/ARGOCD-WEBHOOK-SETUP.md)).
  [Reloader](https://github.com/stakater/Reloader) restarts workloads on ConfigMap/Secret changes,
  [Spegel](https://spegel.dev/) mirrors pulled image layers peer-to-peer across nodes,
  [KEDA](https://keda.sh/) provides opt-in event-driven autoscaling, and custom multi-arch images
  under [`docker/`](docker/) bundle shared coding-agent CLIs across agent namespaces.

### GitOps

[ArgoCD](https://argo-cd.readthedocs.io/) reconciles [`kubernetes/`](kubernetes/) from `main`:

1. `home-ops-root` (bootstrapped via Helmfile) reconciles [`kubernetes/argocd/`](kubernetes/argocd/).
2. [`kubernetes/argocd/applicationset.yaml`](kubernetes/argocd/applicationset.yaml) generates one
   `Application` per directory under `kubernetes/workloads/<folder>/<app>/`.
3. A custom ArgoCD CMP plugin decrypts `*.sops.yaml` files, substitutes `${SECRET_DOMAIN}`, and
   renders `kustomize build --enable-helm`.
4. [Renovate](https://renovatebot.com/) opens PRs for container, Helm chart, GitHub Action, and
   mise tool updates. GitHub Actions runs `task lint` and `task dev:validate:ci` (offline render +
   Kubeconform) on PRs.

### Directories

```sh
📁 .
├── 📁 bootstrap   # Talos & core platform Helmfile bootstrap (Cilium, CoreDNS, cert-manager, ArgoCD)
├── 📁 docker      # Custom multi-arch GHCR container images and shared agent tools
├── 📁 docs        # Architecture, tasks, networking, and per-app runbooks (published via Zensical)
├── 📁 kubernetes
│   ├── 📁 argocd      # Root ApplicationSet and AppProjects
│   ├── 📁 components  # Reusable Kustomize components (SOPS secrets)
│   └── 📁 workloads   # Sync-waved infrastructure namespaces and apps/
├── 📁 scripts     # Bootstrap, rendering, and validation scripts
└── 📁 talos       # Talos Linux machine configs and patches (talhelper)
```

### ArgoCD Sync Waves

```mermaid
graph TD
    Root["Application: home-ops-root"] --> AppSet["ApplicationSet: home-ops"]
    AppSet --> W0["Wave 0: kube-system & longhorn-system<br/>Cilium, CoreDNS, Longhorn, SeaweedFS, local-path, Reloader, VolSync"]
    W0 --> W1["Wave 1: cnpg-system, cert-manager, external-secrets, spegel, keda<br/>CloudNativePG, TLS issuers, 1Password ESO, registry mirror, autoscaling"]
    W1 --> W2["Wave 2: network & tailscale<br/>Envoy Gateway, cloudflared, ExternalDNS, k8s-gateway, error-pages, Tailscale"]
    W2 --> W3["Wave 3: auth & apps/*<br/>Authentik and one namespace per application"]
    W3 --> W4["Wave 4: observability<br/>VictoriaMetrics, VictoriaLogs, vlagent, Alertmanager, Grafana"]
```

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f3a1/512.gif" alt="🎡" width="20" height="20"> Apps

Application manifests live in `kubernetes/workloads/apps/<app>/` with a matching namespace. See
[App Access](docs/APP-ACCESS.md) for routing and [Architecture](docs/ARCHITECTURE.md) for
isolation details.

### Coding Agents & Terminals

- **[Workspace](docs/WORKSPACE-SETUP.md)**: Admin app switcher (Muximux) embedding T3 Code,
  AgentsView, Argo CD, Radar, and OpenClaw behind Authentik admin Google SSO, plus a Rex shortcut.
- **[T3 Code](https://github.com/pingdotgg/t3code)**: Coding-agent control plane and web UI behind
  Authentik admin Google SSO and private Tailscale access ([setup](docs/T3CODE-SETUP.md)).
- **[AgentsView](https://github.com/kenn-io/agentsview)**: Central coding-agent session archive,
  search, and cost dashboard with cluster and device collectors ([setup](docs/AGENTSVIEW-SETUP.md)).
- **[Herdr](https://github.com/herdrdev/herdr)**: Persistent coding-agent terminals with
  [Ovis](https://github.com/devswha/ovis) behind Authentik admin Google SSO
  ([setup](docs/HERDR-SETUP.md)).
- **[Rex](https://www.superlogical.com/rex)**: Persistent Linux terminal sessions for native Rex
  clients over its embedded Tailscale node ([setup](docs/REX-SETUP.md)).
- **[OpenClaw](https://github.com/openclaw/openclaw)**: Personal AI assistant gateway and Control UI
  behind Authentik admin Google SSO ([setup](docs/OPENCLAW-SETUP.md)).
- **[Agent tools](kubernetes/workloads/apps/agent-tools/install-agents.sh)**: Shared init script
  syncing dotfiles and verifying baked-in coding CLIs across OpenClaw, Herdr, Rex, and T3 Code.

### Personal & Utility Apps

- **[Camply](https://github.com/juftin/camply)**: Campsite finder with HA frontend/API/workers,
  CloudNativePG PostgreSQL, Valkey, VictoriaMetrics, Auth0, and Sentry ([setup](docs/CAMPLY-SETUP.md)).
- **[Camply Dev](https://camply.juftin.dev)**: Development deployment tracking Camply Web `main`
  for Cloudflare Pages ([setup](docs/CAMPLY-SETUP.md#development-deployment)).
- **[Lunch Money](https://github.com/juftin/lunchmoney-app)**: MCP server and financial dashboard
  with PostgreSQL, Valkey, and scheduled sync on LAN and Tailscale
  ([setup](docs/LUNCHMONEY-SETUP.md)).
- **[Home Assistant](https://www.home-assistant.io/)**: Home automation over private Tailscale
  HTTPS ([setup](docs/HOME-ASSISTANT-SETUP.md)).
- **[ntfy](https://github.com/binwiederhier/ntfy)**: Push notifications with public read-only
  subscriptions and cluster/Tailscale publishing ([setup](docs/NTFY-SETUP.md)).
- **[echo](https://github.com/mendhak/docker-http-https-echo)**: Public HTTP echo server for testing.

### Observability & Cluster UI

- **[Radar](https://github.com/skyhook-io/radar)**: Kubernetes topology, Hubble traffic, timeline,
  and MCP server behind Authentik admin Google SSO ([setup](docs/RADAR-SETUP.md)).
- **[Longhorn UI](https://longhorn.io/)**: Block storage, snapshot, and backup console behind
  Authentik admin Google SSO (`longhorn.${SECRET_DOMAIN}`).
- **[Grafana](https://grafana.com/)**, **[VictoriaMetrics](https://docs.victoriametrics.com/)**,
  **[Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/)**,
  **[VictoriaLogs](https://docs.victoriametrics.com/victorialogs/)**, and
  **[vlagent](https://docs.victoriametrics.com/victorialogs/vlagent/)**: Cluster metrics,
  alerting, and log aggregation ([observability](docs/OBSERVABILITY.md)).

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f636_200d_1f32b_fe0f/512.gif" alt="😶‍🌫️" width="20" height="20"> Cloud Dependencies

| Service                                   | Use                                                                 |
| ----------------------------------------- | ------------------------------------------------------------------- |
| [1Password](https://1password.com/)       | Secret storage synced into Kubernetes via External Secrets Operator |
| [Cloudflare](https://www.cloudflare.com/) | Public DNS, DNS-01 TLS validation, and Cloudflare Tunnel ingress    |
| [Google Cloud](https://cloud.google.com/) | Google OAuth identity provider for Authentik SSO                    |
| [GitHub](https://github.com/)             | GitOps source of truth, webhooks, GHCR images, Renovate, Actions CI |
| [Tailscale](https://tailscale.com/)       | Private tailnet HTTPS ingress for native clients and internal tools |
| [Slack](https://slack.com/)               | Alertmanager notification delivery                                  |

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f30e/512.gif" alt="🌎" width="20" height="20"> DNS & Networking

Traffic reaches cluster workloads through four paths (see [App Access](docs/APP-ACCESS.md)):

- **Public apps (`envoy-external`)**: Cloudflare Tunnel forwards public hostnames to
  `envoy-external`; `cloudflare-dns` syncs Cloudflare DNS records. Unmatched HTTPS browser
  requests receive a retro 404 page from `network/error-pages`.
- **Protected apps (Authentik)**: `HTTPRoute/authentik-protected` on `envoy-external` forwards
  protected hostnames to Authentik's embedded proxy for Google SSO and `admin-access`/`user-access`
  policies before proxying upstream.
- **Internal LAN apps (`envoy-internal`)**: `k8s-gateway` serves split-horizon LAN DNS pointing at
  `envoy-internal`.
- **Private tailnet apps (`tailscale`)**: The Tailscale Kubernetes operator exposes private HTTPS
  endpoints at `https://<app>.<tailnet-DNS-suffix>` without public exposure.

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f4da/512.gif" alt="📚" width="20" height="20"> Documentation

- **[Architecture](docs/ARCHITECTURE.md)** — Control plane, sync waves, HA posture, coding agents, and isolation
- **[Tasks & Workflows](docs/TASKS.md)** — `task` runner reference, branch testing, validation, and post-merge checks
- **[Cluster Bootstrap](docs/BOOTSTRAP.md)** — Initial Talos and ArgoCD bootstrap and re-sync
- **[Talos & Node Provisioning](docs/TALOS.md)** — Machine configs, [adding nodes](docs/TALOS.md#provisioning-a-new-node), upgrades, and decommissioning
- **[Secrets Management](docs/SECRETS.md)** — 1Password + External Secrets Operator, SOPS + age, and local backups
- **[Networking & DNS](docs/NETWORKING.md)** — LAN IPs, Cilium L2, Envoy Gateway, Cloudflare, `k8s-gateway`, and `cert-manager`
- **[App Access](docs/APP-ACCESS.md)** — Public, internal, Authentik SSO, and Tailscale routing patterns
- **[Authentication](docs/AUTHENTICATION.md)** — Authentik Google SSO, access lists, break-glass recovery, and troubleshooting
- **[Storage, Backups & DR](docs/STORAGE-AND-BACKUPS.md)** — Longhorn tiers, SeaweedFS backupstore, CloudNativePG, VolSync, and DR
- **[Observability](docs/OBSERVABILITY.md)** — VictoriaMetrics, Alertmanager (Slack), Grafana, VictoriaLogs, `vlagent`, and Radar
- **[Tailscale Setup](docs/TAILSCALE-SETUP.md)** — Operator, shared `ingress-proxies`, and tailnet policies

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/2699_fe0f/512.gif" alt="⚙️" width="20" height="20"> Hardware

| Device                   | Count | Processor | Cores | OS Disk    | Data Disk | Memory | OS    | Function               |
| ------------------------ | ----- | --------- | ----- | ---------- | --------- | ------ | ----- | ---------------------- |
| HP EliteDesk 800 G6 Mini | 3     | i5-10500T | 6     | 256GB NVMe | 1TB NVMe  | 32GB   | Talos | Control Plane + Worker |

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f64f/512.gif" alt="🙏" width="20" height="20"> Gratitude and Thanks

- [onedr0p](https://github.com/onedr0p) for [onedr0p/home-ops](https://github.com/onedr0p/home-ops)
  and [onedr0p/cluster-template](https://github.com/onedr0p/cluster-template), which inspired this
  repository's structure and conventions.
- The [Home Operations](https://discord.gg/home-operations) Discord community,
  [container images](https://github.com/home-operations/containers),
  [helm charts](https://github.com/home-operations/charts-mirror), and
  [kubesearch.dev](https://kubesearch.dev/) for ideas and patterns.
