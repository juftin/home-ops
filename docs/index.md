# home-ops

Documentation for [juftin/home-ops](https://github.com/juftin/home-ops) — a GitOps-driven
three-node bare-metal Kubernetes cluster running [Talos Linux](https://www.talos.dev/), reconciled
by [ArgoCD](https://argo-cd.readthedocs.io/), and updated by [Renovate](https://renovatebot.com/)
and GitHub Actions.

## Start Here

- **[Architecture](ARCHITECTURE.md)** — Control plane, sync waves, HA posture, coding agents, and network isolation
- **[Talos & Node Provisioning](TALOS.md)** — Machine configuration, [adding nodes](TALOS.md#provisioning-a-new-node), upgrades, and decommissioning
- **[Cluster Bootstrap](BOOTSTRAP.md)** — Bootstrapping Talos, Cilium, CoreDNS, cert-manager, and ArgoCD
- **[Tasks & Workflows](TASKS.md)** — `task` runner reference, branch testing, and post-merge verification

## Platform Guides

- **[Networking & DNS](NETWORKING.md)** — LAN IP allocation (`192.168.1.0/24`), Cilium L2, Envoy Gateway, Cloudflare Tunnel, `k8s-gateway`, and `cert-manager`
- **[App Access](APP-ACCESS.md)** — Public, internal LAN, Authentik SSO, and Tailscale routing patterns
- **[Authentication](AUTHENTICATION.md)** — Authentik Google SSO, access lists, break-glass recovery, and troubleshooting
- **[Secrets Management](SECRETS.md)** — 1Password + External Secrets Operator, SOPS + age, and local secret workflows
- **[Storage, Backups & DR](STORAGE-AND-BACKUPS.md)** — Longhorn storage tiers, SeaweedFS S3 backupstore, CloudNativePG, etcd snapshots, and DR
- **[Observability](OBSERVABILITY.md)** — VictoriaMetrics, VictoriaLogs, `vlagent`, Alertmanager (Slack), Grafana, and Radar
- **[Tailscale](TAILSCALE-SETUP.md)** — Kubernetes operator, shared `ingress-proxies`, and private tailnet access

## GitOps Sync Flow

```mermaid
graph TD
    Root["Application: home-ops-root"] --> AppSet["ApplicationSet: home-ops"]
    AppSet --> W0["Wave 0: kube-system & longhorn-system<br/>Cilium, CoreDNS, Longhorn, SeaweedFS, local-path, Reloader, VolSync"]
    W0 --> W1["Wave 1: cnpg-system, cert-manager, external-secrets, spegel, keda<br/>CloudNativePG, TLS issuers, 1Password ESO, registry mirror, autoscaling"]
    W1 --> W2["Wave 2: network & tailscale<br/>Envoy Gateway, cloudflared, ExternalDNS, k8s-gateway, error-pages, Tailscale"]
    W2 --> W3["Wave 3: auth & apps/*<br/>Authentik and one namespace per application"]
    W3 --> W4["Wave 4: observability<br/>VictoriaMetrics, VictoriaLogs, vlagent, Alertmanager, Grafana"]
```

## Hardware

| Device                   | Count | Processor | Cores | OS Disk    | Data Disk | Memory | OS    | Function               |
| ------------------------ | ----- | --------- | ----- | ---------- | --------- | ------ | ----- | ---------------------- |
| HP EliteDesk 800 G6 Mini | 3     | i5-10500T | 6     | 256GB NVMe | 1TB NVMe  | 32GB   | Talos | Control Plane + Worker |
