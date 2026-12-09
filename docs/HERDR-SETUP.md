# Herdr Setup

[Herdr](https://github.com/herdrdev/herdr) runs its headless server alongside
[Ovis](https://github.com/devswha/ovis) at `https://herdr.${SECRET_DOMAIN}`.
Admin Google SSO protects the hostname; the web UI also requires its own token. Agents run
inside this pod, with repositories in `/workspace`. Existing laptop and Paseo sessions remain
separate.

## Token

Before syncing, create a **Login** item named `herdr` in the 1Password **homelab** vault.
Set its website to the Herdr hostname and generate a strong password with at least 32 random
bytes. External Secrets copies the item's `password` field into `herdr-secret` as
`HERDR_WEB_TOKEN`, which the pod exposes to Ovis as `OVIS_TOKEN`. The app requires
the Secret and a nonempty token at startup. Reloader restarts the pod when the Secret changes.

Open the hostname, complete Google SSO, and enter the token from 1Password when the UI asks.
Device pairing remains available. This deployment uses a public HTTPS proxy, so leave
`OVIS_TAILSCALE_SERVE_ONLY` disabled.
Pomerium preserves the original host and forwards WebSocket upgrades to port 7317.
No new Google OAuth callback registration is required.

## Runtime and Storage

- Herdr is built into `ghcr.io/juftin/home-ops/herdr` (from `docker/herdr/Dockerfile`), based on
  `node:24.22.1-bookworm` with Bun (`oven/bun:1.4.4-debian`), pinned Herdr (**v0.9.5**), pre-built
  Ovis (**v0.5.9**) at `/opt/herdr`, and the shared coding CLIs baked into `/opt/agent-tools/bin`.
  Both x86-64 and ARM64 builds are verified via pinned SHA-256 checksums.
- Kubernetes supervises the foreground Herdr and Ovis servers together. If either exits,
  the container restarts. Shutdown signals both processes and allows up to 60 seconds for saving
  state and releasing terminals. Herdr can restore saved layouts and resume supported agents;
  running processes do not survive pod replacement.
- A 5 GiB `node-local` home PVC persists `/home/herdr`: Herdr configuration, session state,
  coding tools, provider credentials, transcripts, and Ovis device and push state.
  On upgrade, Ovis migrates the legacy `~/.config/herdr-web-ui` directory to `~/.config/ovis`
  and leaves a symlink at the old path.
  A separate 20 GiB PVC persists `/workspace`. Back up both: storage is tied to its node.
- The app runs as UID/GID 1000 with no Kubernetes token, host mounts, or elevated privileges.
  Cilium permits ingress only from the Pomerium proxy on TCP 7317. Egress permits cluster
  DNS and public HTTP/HTTPS/SSH; other agents, cluster APIs, LAN, tailnet, and metadata addresses
  are blocked. Remote-PC access over SSH is limited to public addresses by this policy.
- Ovis runs directly through `server/index.ts`, with automatic updates and anonymous
  telemetry disabled. Upgrade through Git: update versions and matching checksums in
  `docker/herdr/Dockerfile`, then validate and rebuild the image.
  The app's source updater cannot update this image installation.

## Coding Tools and Provider Setup

Codex, Claude Code, Antigravity, `gh`, uv, and Spec Kit (`specify`) are baked into
`/opt/agent-tools/bin` inside `ghcr.io/juftin/home-ops/herdr`. The `install-agents` init container
runs the shared `agent-tools` script to sync agent configuration from `jufty-bot/dotfiles` into
`/home/herdr` and verify the baked-in CLIs. Herdr has its own credentials, separate from the other
apps.

```bash
kubectl logs -n herdr deployment/herdr -c install-agents
kubectl exec -n herdr deployment/herdr -c app -- herdr --version
kubectl exec -n herdr deployment/herdr -c app -- codex --version
kubectl exec -n herdr deployment/herdr -c app -- uv --version
kubectl exec -n herdr deployment/herdr -c app -- specify --version
kubectl exec -it -n herdr deployment/herdr -c app -- codex login --device-auth
kubectl exec -it -n herdr deployment/herdr -c app -- claude
kubectl exec -it -n herdr deployment/herdr -c app -- agy
kubectl exec -it -n herdr deployment/herdr -c app -- gh auth login
```

Authenticate the providers you use, clone repositories into `/workspace`, and create a workspace
in the browser. The same terminal can be reached through the TUI:

```bash
kubectl exec -it -n herdr deployment/herdr -c app -- herdr
```

## Validation and Branch Testing

```bash
task lint
task dev:validate
task dev:start
kubectl get externalsecret -n herdr herdr
kubectl rollout status -n herdr deployment/herdr --timeout=10m
kubectl get ingress -n herdr herdr
# Check Google SSO, Ovis token authentication, and a live agent terminal in the browser.
# Verify /denied and /logged-out, and check that saved workspaces survive a pod restart.
task dev:stop
```

Always run `task dev:stop` after branch testing, including when a check fails. Check that a
signed-out request to the public hostname redirects to Google. A direct unauthenticated request
to `/api/session` must return HTTP 401; `/api/health` is intentionally public and verifies both
the web server and Herdr socket. Confirm DNS/public HTTPS work from the pod and connections to
the Kubernetes API, another agent, node/LAN addresses, and `169.254.169.254` fail, as described in
[agent isolation](ARCHITECTURE.md#agent-isolation).
