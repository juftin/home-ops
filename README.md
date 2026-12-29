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

This is a mono repository for my home infrastructure and bare-metal Kubernetes cluster. Everything is managed following Infrastructure as Code (IaC) and GitOps principles using [Talos Linux](https://www.talos.dev/), [Kubernetes](https://kubernetes.io/), [ArgoCD](https://argo-cd.readthedocs.io/), [Renovate](https://renovatebot.com/), and [GitHub Actions](https://github.com/features/actions).

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f331/512.gif" alt="🌱" width="20" height="20"> Kubernetes

The cluster runs on bare metal with [Talos Linux](https://www.talos.dev/) managed via [talhelper](https://budimanjojo.github.io/talhelper/) (see [Talos & Node Provisioning](docs/TALOS.md)) and bootstrapped with Helmfile (see [Cluster Bootstrap](docs/BOOTSTRAP.md)). Workloads use node-local NVMe storage (`local-path-provisioner`) and replicated distributed storage ([Longhorn](https://longhorn.io/)).

### Core Components

- **Networking**: [Cilium](https://github.com/cilium/cilium) provides eBPF networking, Hubble observability, and `CiliumNetworkPolicy` workload isolation. [Envoy Gateway](https://github.com/envoyproxy/gateway) implements the Kubernetes Gateway API for public (`envoy-external`) and internal (`envoy-internal`) HTTP routing. [cloudflared](https://github.com/cloudflare/cloudflared) exposes public routes through a Cloudflare Tunnel, [ExternalDNS](https://github.com/kubernetes-sigs/external-dns) manages public Cloudflare DNS, [k8s-gateway](https://github.com/k8s-gateway/k8s-gateway) resolves internal LAN routes, and [Tailscale](https://tailscale.com/) provides private tailnet HTTPS access (see [Tailscale setup](docs/TAILSCALE-SETUP.md)).
- **Identity & Security**: [Authentik](https://goauthentik.io/) fronts protected endpoints with Google SSO and admin/user authorization policies (see [Authentik migration](docs/AUTHENTIK-MIGRATION.md)); Pomerium is retired with its claims retained for rollback. [cert-manager](https://github.com/cert-manager/cert-manager) issues TLS certificates. [External Secrets Operator](https://github.com/external-secrets/external-secrets) syncs app secrets from [1Password](https://1password.com/), while [SOPS](https://github.com/getsops/sops) with [age](https://github.com/FiloSottile/age) encrypts cluster bootstrap and shared secrets committed to Git.
- **Storage & Data Protection**: [Longhorn](https://longhorn.io/) provides cross-node replicated block storage and recurring snapshots, [local-path-provisioner](https://github.com/rancher/local-path-provisioner) provisions node-local NVMe PersistentVolumes, [snapshot-controller](https://github.com/kubernetes-csi/external-snapshotter) provides CSI `VolumeSnapshot` support, and [VolSync](https://volsync.readthedocs.io/) handles asynchronous PVC backups.
- **Observability**: [victoria-metrics-k8s-stack](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-metrics-k8s-stack) runs VMSingle (90-day retention, `50Gi`), VMAgent, VMAlert, Alertmanager (Slack notifications), and Grafana. [victoria-logs-single](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-logs-single) stores pod logs for 30 days (`20Gi`) shipped by [victoria-logs-collector](https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-logs-collector) (`vlagent`, `1GB` buffer cap), [prometheus-operator-crds](https://github.com/prometheus-community/helm-charts/tree/main/charts/prometheus-operator-crds) owns `monitoring.coreos.com/v1` CRDs, [metrics-server](https://github.com/kubernetes-sigs/metrics-server) supplies resource metrics, and [Radar](https://github.com/skyhook-io/radar) provides cluster topology, Hubble traffic, and MCP diagnostics.
- **Automation & Operations**: [ArgoCD](https://argo-cd.readthedocs.io/) continuously reconciles cluster state from Git with GitHub push webhooks (see [webhook setup](docs/ARGOCD-WEBHOOK-SETUP.md)), [Reloader](https://github.com/stakater/Reloader) restarts workloads on ConfigMap/Secret changes, [Spegel](https://spegel.dev/) provides a peer-to-peer cluster-local registry mirror so image pulls survive upstream registry outages, [KEDA](https://keda.sh/) enables opt-in event-driven workload autoscaling, and [Agent tools](kubernetes/workloads/apps/agent-tools/install-agents.sh) distributes shared coding-agent CLIs across agent namespaces.

### GitOps

[ArgoCD](https://argo-cd.readthedocs.io/) watches the [`kubernetes/`](kubernetes/) directory and keeps the cluster in sync with `main`.

1. `home-ops-root` (bootstrapped via Helmfile) reconciles [`kubernetes/argocd/`](kubernetes/argocd/).
2. [`kubernetes/argocd/applicationset.yaml`](kubernetes/argocd/applicationset.yaml) discovers every workload under `kubernetes/workloads/<folder>/<app>/` and generates one ArgoCD `Application` per directory.
3. Each `Application` renders through a custom ArgoCD CMP plugin that decrypts `*.sops.yaml` files, substitutes `${SECRET_DOMAIN}`, and runs `kustomize build --enable-helm`.
4. [Renovate](https://renovatebot.com/) opens PRs for container, Helm chart, GitHub Action, and mise tool updates. GitHub Actions validates formatting (`task lint`) and offline manifest rendering + Kubeconform schemas (`task dev:validate:ci`) on every PR before ArgoCD reconciles changes after merge.

### Directories

```sh
📁 .
├── 📁 bootstrap   # Talos & core platform Helmfile bootstrap (Cilium, CoreDNS, cert-manager, ArgoCD)
├── 📁 docs        # Architecture, tasks, networking, and per-app setup runbooks
├── 📁 kubernetes
│   ├── 📁 argocd      # Root ApplicationSet and AppProjects
│   ├── 📁 components  # Reusable Kustomize components (SOPS secrets)
│   └── 📁 workloads   # Sync-waved infrastructure namespaces and apps/
├── 📁 scripts     # Bootstrap, rendering, and validation scripts
└── 📁 talos       # Talos Linux machine configs and patches (talhelper)
```

### ArgoCD Workflow

The `ApplicationSet` assigns sync waves by folder so foundational networking, certificates, and secrets become healthy before applications and observability workloads sync:

```mermaid
graph TD
    Root["Application: home-ops-root"] --> AppSet["ApplicationSet: home-ops"]
    AppSet --> W0["Wave 0: kube-system & longhorn-system<br/>cilium, coredns, longhorn, storage, reloader"]
    W0 --> W1["Wave 1: cert-manager, external-secrets, spegel & keda<br/>TLS issuers, secrets, registry mirror, autoscaling"]
    W1 --> W2["Wave 2: network & tailscale<br/>envoy-gateway, pomerium, cloudflared, DNS, tailscale"]
    W2 --> W3["Wave 3: apps/*<br/>one namespace per application"]
    W3 --> W4["Wave 4: observability<br/>VictoriaMetrics, VictoriaLogs, vlagent, Grafana, Alertmanager"]
```

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f3a1/512.gif" alt="🎡" width="20" height="20"> Apps

Application manifests live in `kubernetes/workloads/apps/<app>/` with a dedicated namespace matching each app name. See [App access](docs/APP-ACCESS.md) for routing patterns and [Architecture](docs/ARCHITECTURE.md) for isolation details.

### Coding Agents & Terminals

- **[Workspace](docs/WORKSPACE-SETUP.md)**: Admin app switcher powered by Muximux with opaque browser routes for T3 Code, AgentsView, Argo CD, Radar, and OpenClaw, plus a Rex shortcut.
- **[T3 Code](https://github.com/pingdotgg/t3code)**: Self-hosted coding-agent control plane and web UI behind admin Google SSO and private Tailscale access ([setup](docs/T3CODE-SETUP.md)).
- **[AgentsView](https://github.com/kenn-io/agentsview)**: Central coding-agent session archive, search, and cost dashboard with collectors for local devices and cluster agents ([setup](docs/AGENTSVIEW-SETUP.md)).
- **[Herdr](https://github.com/herdrdev/herdr)**: Persistent coding-agent terminals with [Ovis](https://github.com/devswha/ovis) behind admin Google SSO ([setup](docs/HERDR-SETUP.md)).
- **[Rex](https://www.superlogical.com/rex)**: Persistent Linux terminal sessions for native Rex clients with owner-only access over Tailscale ([setup](docs/REX-SETUP.md)).
- **[OpenClaw](https://github.com/openclaw/openclaw)**: Personal AI assistant gateway and Control UI behind admin Google SSO ([setup](docs/OPENCLAW-SETUP.md)).
- **[Agent Sandboxes](docs/AGENT-SANDBOX-SETUP.md)**: Isolated Kata Containers microVM sandboxes with Docker-in-Docker, Longhorn split storage, Cilium default-deny isolation, and private Tailscale access.
- **[Agent tools](kubernetes/workloads/apps/agent-tools/install-agents.sh)**: Shared init installer for Codex, OpenCode, Claude Code, Antigravity, GitHub CLI, uv, and Spec Kit across agent namespaces.

### Personal & Utility Apps

- **[Camply](https://github.com/juftin/camply)**: The campsite finder ⛺️ for recreation.gov and beyond, with frontend, API backend, Celery worker/beat, and PostgreSQL ([setup](docs/CAMPLY-SETUP.md)).
- **[Camply Dev](https://camply.juftin.dev)**: Camply Web builds from `main` for development and Cloudflare Pages ([setup](docs/CAMPLY-SETUP.md#development-deployment)).
- **[Lunch Money](https://github.com/juftin/lunchmoney-app)**: MCP server and financial dashboard with PostgreSQL, Valkey, and scheduled sync, accessible on LAN and Tailscale ([setup](docs/LUNCHMONEY-SETUP.md)).
- **[Home Assistant](https://www.home-assistant.io/)**: Home automation with private Tailscale HTTPS access ([setup and migration](docs/HOME-ASSISTANT-SETUP.md)).
- **[ntfy](https://github.com/binwiederhier/ntfy)**: Self-hosted pub-sub push notifications with public subscriptions and publishing restricted to cluster and Tailscale traffic ([setup](docs/NTFY-SETUP.md)).
- **[echo](https://github.com/mendhak/docker-http-https-echo)**: Simple HTTP/HTTPS echo server for testing.

### Observability & Cluster UI

- **[Radar](https://github.com/skyhook-io/radar)**: Kubernetes topology, Hubble traffic, resource, and event explorer with built-in MCP server behind admin Google SSO ([setup](docs/RADAR-SETUP.md)).
- **[Grafana](https://grafana.com/)**, **[VictoriaMetrics](https://docs.victoriametrics.com/)**, **[Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/)**, **[VictoriaLogs](https://docs.victoriametrics.com/victorialogs/)**, and **[vlagent](https://docs.victoriametrics.com/victorialogs/vlagent/)**: Cluster metrics, alerting, and log aggregation.

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f636_200d_1f32b_fe0f/512.gif" alt="😶‍🌫️" width="20" height="20"> Cloud Dependencies

While workloads are self-hosted on bare metal, a few cloud services handle DNS, ingress tunneling, identity, secrets, and CI to avoid chicken-and-egg problems:

| Service                                   | Use                                                                    |
| ----------------------------------------- | ---------------------------------------------------------------------- |
| [1Password](https://1password.com/)       | Secret storage synced into Kubernetes via External Secrets Operator    |
| [Cloudflare](https://www.cloudflare.com/) | Public DNS, TLS validation, and Cloudflare Tunnel ingress              |
| [Google Cloud](https://cloud.google.com/) | Google OAuth identity provider for Pomerium SSO                        |
| [GitHub](https://github.com/)             | GitOps source of truth, webhooks, Renovate PRs, and GitHub Actions CI  |
| [Tailscale](https://tailscale.com/)       | Private tailnet HTTPS ingress for native clients and internal services |
| [Slack](https://slack.com/)               | Alertmanager notification delivery                                     |

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f30e/512.gif" alt="🌎" width="20" height="20"> DNS & Networking

Traffic reaches cluster workloads through four well-defined paths (see [App access](docs/APP-ACCESS.md)):

- **Public apps (`envoy-external`)**: Cloudflare Tunnel routes public hostnames to the `envoy-external` Gateway; `cloudflare-dns` syncs public DNS records automatically.
- **Retro 404**: Envoy Gateway serves a retro fallback directly via `HTTPRouteFilter` when a browser requests an unmatched HTTPS route on the public gateway.
- **OAuth-protected apps (`pomerium`)**: Explicit Cloudflare Tunnel rules forward protected hostnames to `pomerium-proxy`, which enforces Google SSO and `Admins`/`Users` PPL policies before proxying to backend Services.
- **Internal LAN apps (`envoy-internal`)**: `k8s-gateway` serves split-horizon LAN DNS pointing directly at the `envoy-internal` Gateway.
- **Private tailnet apps (`tailscale`)**: The Tailscale Kubernetes operator exposes native-client and admin services over HTTPS at `https://<app>.<tailnet-DNS-suffix>` without public exposure.

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f4da/512.gif" alt="📚" width="20" height="20"> Documentation

- **[Architecture](docs/ARCHITECTURE.md)** — Control plane, sync waves, agent isolation, and network layout
- **[Tasks](docs/TASKS.md)** — `task` runner reference, branch testing workflow, and offline validation
- **[Bootstrap](docs/BOOTSTRAP.md)** — Initial Talos and ArgoCD cluster bootstrap process
- **[Talos & Node Provisioning](docs/TALOS.md)** — Talos Linux configuration, [provisioning new nodes](docs/TALOS.md#provisioning-a-new-node), upgrades, and decommissioning
- **[Secrets Management](docs/SECRETS.md)** — 1Password + External Secrets Operator, SOPS + age, and local secret workflows
- **[Networking & DNS](docs/NETWORKING.md)** — LAN IP allocation, Cilium L2, Envoy Gateway, Cloudflare, `k8s-gateway`, and `cert-manager`
- **[Storage, Backups & DR](docs/STORAGE-AND-BACKUPS.md)** — Longhorn replicated storage, `local-path-provisioner`, `snapshot-controller`, VolSync, and cluster disaster recovery
- **[Cluster HA & Redundancy Plan](docs/CLUSTER-HA-PLAN.md)** — Phased rollout for replicated storage, workload HA, and disaster recovery
- **[Observability](docs/OBSERVABILITY.md)** — VictoriaMetrics, Alertmanager (Slack), Grafana, VictoriaLogs, `vlagent`, and Radar
- **[App Access](docs/APP-ACCESS.md)** — Public, internal, Pomerium OAuth, and Tailscale routing patterns
- **[Google OAuth Setup](docs/GOOGLE-OAUTH-SETUP.md)** & **[OIDC Troubleshooting](docs/OIDC-TROUBLESHOOTING.md)** — SSO configuration and debugging
- **[Gateway Onboarding Checklist](docs/GATEWAY-ONBOARDING-CHECKLIST.md)** & **[Post-Merge Verification](docs/POST-MERGE-VERIFICATION.md)** — Operational checklists

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/2699_fe0f/512.gif" alt="⚙️" width="20" height="20"> Hardware

| Device                   | Count | Processor | Cores | OS Disk    | Data Disk | Memory | OS    | Function   |
| ------------------------ | ----- | --------- | ----- | ---------- | --------- | ------ | ----- | ---------- |
| HP EliteDesk 800 G6 Mini | 3     | i5-10500T | 6     | 256GB NVMe | 1TB NVMe  | 32GB   | Talos | Kubernetes |

______________________________________________________________________

## <img src="https://fonts.gstatic.com/s/e/notoemoji/latest/1f64f/512.gif" alt="🙏" width="20" height="20"> Gratitude and Thanks

- [onedr0p](https://github.com/onedr0p) for [onedr0p/home-ops](https://github.com/onedr0p/home-ops) and [onedr0p/cluster-template](https://github.com/onedr0p/cluster-template), which inspired this repository's structure and conventions.
- The [Home Operations](https://discord.gg/home-operations) Discord community, [container images](https://github.com/home-operations/containers), [helm charts](https://github.com/home-operations/charts-mirror), and [kubesearch.dev](https://kubesearch.dev/) for ideas and patterns.
