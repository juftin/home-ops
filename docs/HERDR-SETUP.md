# Herdr Setup

[Herdr](https://github.com/herdrdev/herdr) runs its headless server alongside
[Ovis](https://github.com/devswha/ovis) at `https://herdr.${SECRET_DOMAIN}` behind Authentik admin
Google SSO and Ovis token authentication. Repositories live in `/workspace`.

## Token (1Password)

Create a **Login** item named `herdr` in the **homelab** vault with a random password of at least
32 bytes. External Secrets syncs `password` into `herdr-secret` as `HERDR_WEB_TOKEN` (exposed to
Ovis as `OVIS_TOKEN`). Reloader restarts the pod on changes. Leave `OVIS_TAILSCALE_SERVE_ONLY`
disabled because Ovis runs behind Authentik's HTTPS proxy.

Open `https://herdr.${SECRET_DOMAIN}`, complete Google SSO, and enter the token from 1Password.

## Runtime and Storage

- **Image**: `ghcr.io/juftin/home-ops/herdr:latest`, built from
  [`docker/herdr/Dockerfile`](https://github.com/juftin/home-ops/blob/main/docker/herdr/Dockerfile)
  with pinned Herdr and pre-built Ovis binaries (SHA-256 verified for `amd64`/`arm64`) plus shared
  coding CLIs. Upgrade by updating versions and checksums in the Dockerfile; Ovis auto-updates and
  telemetry are disabled.
- **Process supervision**: One container supervises Herdr and Ovis together (port `7317`, Unix
  socket `/home/herdr/.config/herdr/herdr.sock`); either exiting restarts the pair. Graceful
  shutdown allows 60 seconds.
- **Storage** (1 non-root replica, `Recreate`):
  - `herdr-home-longhorn` (`10Gi`, `longhorn`) -> `/home/herdr`: Herdr config, layouts, transcripts,
    credentials, and Ovis device/push state.
  - `herdr-workspace-longhorn` (`20Gi`, `longhorn-backup`) -> `/workspace`: repositories.
  - `herdr-agentsview-data-longhorn` (`2Gi`, `longhorn`) -> `/data`: AgentsView collector archive.
- **Network policy**: Allows ingress on TCP `7317` only from `authentik` server pods. Egress
  allows `agentsview-db:5432`, cluster DNS, and public HTTP/HTTPS/SSH (see
  [Agent Isolation](ARCHITECTURE.md#agent-isolation)).

## Coding Tools and TUI

Shared CLIs (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`) and dotfiles sync work
as described in [Coding Agents](ARCHITECTURE.md#coding-agents). Authenticate providers inside the
pod, or attach directly with the Herdr TUI:

```sh
kubectl logs -n herdr deployment/herdr -c install-agents
kubectl exec -it -n herdr deployment/herdr -c app -- codex login --device-auth
kubectl exec -it -n herdr deployment/herdr -c app -- claude
kubectl exec -it -n herdr deployment/herdr -c app -- gh auth login
kubectl exec -it -n herdr deployment/herdr -c app -- herdr
```

## Verify

```sh
kubectl get externalsecret -n herdr herdr
kubectl rollout status -n herdr deployment/herdr --timeout=10m
kubectl get httproute -n authentik authentik-protected
```

Confirm unauthenticated requests to `https://herdr.${SECRET_DOMAIN}` redirect to Authentik. Inside
the pod, `/api/session` must return HTTP `401` and `/api/health` must return HTTP `200` (checking
both Ovis and the Herdr socket).
