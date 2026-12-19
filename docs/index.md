# home-ops

Documentation for [juftin/home-ops](https://github.com/juftin/home-ops) — a GitOps-driven bare-metal Kubernetes homelab running on [Talos Linux](https://www.talos.dev/), reconciled by [ArgoCD](https://argo-cd.readthedocs.io/), and kept up to date by [Renovate](https://renovatebot.com/) and GitHub Actions.

## Start Here

- **[Architecture](ARCHITECTURE.md)** — Control plane, sync waves, agent isolation, and workload layout
- **[Talos & Node Provisioning](TALOS.md)** — Machine configuration, [provisioning new bare-metal nodes](TALOS.md#provisioning-a-new-node), upgrades, and decommissioning
- **[Cluster Bootstrap](BOOTSTRAP.md)** — Bootstrapping Talos, Cilium, CoreDNS, cert-manager, and ArgoCD from scratch
- **[Tasks & Workflows](TASKS.md)** — `task` runner reference, branch testing workflow, and offline validation

## Platform Guides

- **[Networking & DNS](NETWORKING.md)** — LAN IP allocation (`192.168.1.0/24`), Cilium L2, Envoy Gateway, Cloudflare Tunnel, `k8s-gateway`, and `cert-manager`
- **[App Access](APP-ACCESS.md)** — Public, internal LAN, Pomerium OAuth, and Tailscale routing patterns
- **[Secrets Management](SECRETS.md)** — 1Password + External Secrets Operator, SOPS + age, and local secret workflows
- **[Storage, Backups & DR](STORAGE-AND-BACKUPS.md)** — `local-path-provisioner`, `snapshot-controller`, VolSync, and disaster recovery
- **[Cluster HA & Redundancy Plan](CLUSTER-HA-PLAN.md)** — Phased rollout for replicated storage, workload HA, and disaster recovery
- **[CNPG Authentik Migration](CNPG-AUTHENTIK-MIGRATION.md)** — Staged CloudNativePG cutover for Authentik's PostgreSQL (unfinished)
- **[Observability](OBSERVABILITY.md)** — Prometheus, Alertmanager (Slack), Grafana, Loki, Alloy, and Radar
- **[Authentication](GOOGLE-OAUTH-SETUP.md)** — Pomerium Google SSO (`Admins`/`Users`), onboarding checklists, and troubleshooting

## GitOps Sync Flow

```mermaid
graph TD
    Root["Application: home-ops-root"] --> AppSet["ApplicationSet: home-ops"]
    AppSet --> W0["Wave 0: kube-system & longhorn-system<br/>cilium, coredns, longhorn, storage, reloader"]
    W0 --> W1["Wave 1: cert-manager & external-secrets<br/>TLS issuers, 1Password ClusterSecretStore"]
    W1 --> W2["Wave 2: network & tailscale<br/>envoy-gateway, pomerium, cloudflared, DNS, tailscale"]
    W2 --> W3["Wave 3: apps/*<br/>one namespace per application"]
    W3 --> W4["Wave 4: observability<br/>prometheus, alertmanager, grafana, loki, alloy"]
```

## Hardware

| Device                   | Count | Processor | Cores | OS Disk    | Data Disk | Memory | OS    | Function   |
| ------------------------ | ----- | --------- | ----- | ---------- | --------- | ------ | ----- | ---------- |
| HP EliteDesk 800 G6 Mini | 1     | i5-10500T | 6     | 256GB NVMe | 1TB NVMe  | 32GB   | Talos | Kubernetes |
