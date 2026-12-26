# T3 Code Setup

[T3 Code](https://github.com/pingdotgg/t3code) runs its headless server and bundled web UI at
`https://t3code.${SECRET_DOMAIN}` behind Authentik admin Google SSO and device pairing. For native
desktop, iOS, and Android clients (or direct browser access without SSO redirects), use the private
Tailscale endpoint `https://t3code.<tailnet-DNS-suffix>` ([Tailscale Setup](TAILSCALE-SETUP.md)).

## Access and Pairing

T3 Code uses one-time pairing links (valid for 5 minutes) instead of a static password Secret. The
`t3code` namespace reuses `agentsview` (for the collector sidecar) and `tailscale-config`.

- **Browser via Authentik SSO**: Open `https://t3code.${SECRET_DOMAIN}` and complete Google SSO
  first so the session cookie exists (OAuth redirects drop `#token=...` fragments), then generate a
  pairing link:

  ```sh
  kubectl exec -n t3code deployment/t3code -c app -- \
    t3 auth pairing create --label browser --base-url "https://t3code.<your-domain>"
  ```

- **Native client / Tailscale**:

  ```sh
  kubectl exec -n t3code deployment/t3code -c app -- sh -c \
    't3 auth pairing create --label mobile --base-url "https://t3code.${TAILSCALE_DNS_SUFFIX}"'
  ```

Open the printed URL or paste the raw token on `/pair`. Treat pairing URLs and tokens like
passwords.

## Runtime and Storage

- **Image**: `ghcr.io/juftin/home-ops/t3code:latest`, built from
  [`docker/t3code/Dockerfile`](https://github.com/juftin/home-ops/blob/main/docker/t3code/Dockerfile)
  with the pinned official `t3` release (SHA-256 verified for `amd64`/`arm64`), headless Chromium
  libraries/fonts, and shared coding CLIs. Upgrade by updating `T3CODE_VERSION` and checksums in
  the Dockerfile.
- **Server**: `start.sh` runs `/opt/t3code/t3 serve` on `0.0.0.0:3773` (`workingDir: /workspace`,
  `T3CODE_HOME=/home/node/.t3`, `T3CODE_ENVIRONMENT_LABEL=home-ops`,
  `T3CODE_SERVER_BROWSER_SANDBOX=0`, `T3CODE_TELEMETRY_ENABLED=false`) and redacts startup pairing
  credentials from stdout so `vlagent`/VictoriaLogs never store them.
- **Storage** (1 non-root replica, `Recreate`):
  - `t3code-home-longhorn` (`80Gi`, `longhorn`) -> `/home/node`: SQLite DB, pairing state, default
    managed worktrees (`/home/node/.t3/worktrees`), credentials, and dotfiles.
  - `t3code-workspace-longhorn` (`20Gi`, `longhorn-backup`) -> `/workspace`: Git repositories (set
    **Worktrees directory** to `/workspace/worktrees` in Settings to store worktrees here).
  - `t3code-agentsview-data-longhorn` (`2Gi`, `longhorn`) -> `/data`: AgentsView collector archive.
  - `512Mi` memory `emptyDir` -> `/dev/shm` for headless Chromium preview tabs.
- **Network policy** (`t3code-isolation`): Allows ingress on TCP `3773` only from `authentik`
  server pods, `workspace`, and Tailscale `ingress-proxies`. Egress allows `agentsview-db:5432`,
  cluster DNS, and public HTTP/HTTPS/SSH (see [Agent Isolation](ARCHITECTURE.md#agent-isolation)).

## Sandboxing Notes

- **Codex**: Supervised/Auto sandboxes require unprivileged user namespaces. Use **Full access**
  (the default for new threads), relying on pod and Cilium isolation.
- **Preview browser**: `T3CODE_SERVER_BROWSER_SANDBOX=0` disables Chrome's user-namespace sandbox
  under `RuntimeDefault` seccomp; Chromium libraries and `/dev/shm` are preconfigured.

## Coding Tools and Provider Setup

Shared CLIs (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`) and dotfiles sync work
as described in [Coding Agents](ARCHITECTURE.md#coding-agents). Authenticate providers inside the
pod or in **Settings → Providers**:

```sh
kubectl logs -n t3code deployment/t3code -c install-agents
kubectl exec -it -n t3code deployment/t3code -c app -- codex login --device-auth
kubectl exec -it -n t3code deployment/t3code -c app -- claude
kubectl exec -it -n t3code deployment/t3code -c app -- gh auth login
```

T3 Code isolates its Antigravity provider profile under
`/home/node/.t3/userdata/providers/antigravity` and ignores `GEMINI_HOME`, so authenticate
Antigravity in **Settings → Providers** rather than `agy` in the shell. The AgentsView collector
sets `ANTIGRAVITY_CLI_DIR` to the default provider profile's `antigravity-acp` directory
(`<sha256("antigravity")>`). If you add extra named Antigravity instances, list their paths under
`[agents.antigravity-cli]` `dirs` in `/data/agentsview/config.toml` and unset
`ANTIGRAVITY_CLI_DIR`.

## Verify

```sh
kubectl get externalsecret -n t3code agentsview tailscale-config
kubectl get pvc -n t3code
kubectl rollout status -n t3code deployment/t3code --timeout=10m
kubectl get ingress -n t3code t3code-tailscale
kubectl get httproute -n authentik authentik-protected
kubectl logs -n t3code deployment/t3code -c agentsview
```

Confirm unauthenticated requests to `https://t3code.${SECRET_DOMAIN}` redirect to Authentik. Over
Tailscale or `http://127.0.0.1:3773` inside the pod, `/api/auth/session` should return
`"authenticated":false` and `/.well-known/t3/environment` should return HTTP `200` with
`"label":"home-ops"`.
