# OpenClaw Setup

[OpenClaw](https://github.com/openclaw/openclaw) runs its gateway and Control UI on port `18789` at
`https://openclaw.${SECRET_DOMAIN}` behind Authentik admin Google SSO, with token authentication
and device pairing enabled.

## Gateway Token (1Password)

Create a **Login** item named `openclaw` in the **homelab** vault with URL
`https://openclaw.${SECRET_DOMAIN}` and a random password of at least 32 bytes. External Secrets
syncs `password` to `openclaw-secret` as `OPENCLAW_GATEWAY_TOKEN`. Reloader restarts the pod on
changes.

## Provider Setup and Browser Pairing

Configure model providers and optional messaging channels inside the pod (stored on the PVC, never
in Git):

```sh
kubectl exec -it -n openclaw deployment/openclaw -c app -- openclaw configure
```

Keep gateway mode `local`, bind `lan`, token auth, and the managed HTTPS origins (`openclaw.` and
`workspace.`). Open the UI, complete Google SSO, enter the gateway token, and approve the browser
device request:

```sh
kubectl exec -n openclaw deployment/openclaw -c app -- openclaw devices list
kubectl exec -n openclaw deployment/openclaw -c app -- openclaw devices approve <request-id>
```

Do not disable device pairing. See the official
[Control UI](https://docs.openclaw.ai/web/control-ui) and
[Docker](https://docs.openclaw.ai/install/docker) docs.

## Coding Agents

Shared CLIs (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`) and dotfiles sync work
as described in [Coding Agents](ARCHITECTURE.md#coding-agents). Authenticate agent CLIs inside the
pod separately from OpenClaw's own model provider settings:

```sh
kubectl logs -n openclaw deployment/openclaw -c install-agents
kubectl exec -it -n openclaw deployment/openclaw -c app -- codex login --device-auth
kubectl exec -it -n openclaw deployment/openclaw -c app -- gh auth login
```

## Runtime and Storage

- **Image**: `ghcr.io/juftin/home-ops/openclaw:latest`, built from
  [`docker/openclaw/Dockerfile`](https://github.com/juftin/home-ops/blob/main/docker/openclaw/Dockerfile)
  on top of `ghcr.io/openclaw/openclaw`.
- **Storage** (1 non-root replica, `Recreate`):
  - `openclaw-home-longhorn` (`20Gi`, `longhorn`) -> `/home/node`: `.openclaw` state, workspaces,
    and provider credentials.
  - `openclaw-agentsview-data-longhorn` (`2Gi`, `longhorn`) -> `/data`: AgentsView collector
    archive.
- **Init containers**: `fix-home-perms` ensures `/home/node` stays owned by `1000:1000` (`0750`);
  `config` seeds `.openclaw/openclaw.json` on first boot and ensures both managed origins stay
  allowlisted (trusting forwarded headers from `10.42.0.0/16`); `install-agents` syncs dotfiles.
- **Probes**: Startup and readiness use `/startupz`; liveness uses `/healthz` so a messaging
  channel outage does not pull the Control UI out of service.
- **Lunch Money access**: Egress policy allows only
  `http://lunchmoney-app.lunchmoney.svc.cluster.local:8000` (API/MCP); PostgreSQL and Valkey
  remain blocked. App-level credentials still apply.
- **Network policy**: Allows ingress on TCP `18789` only from `authentik` server pods and
  `workspace`. Egress allows `agentsview-db:5432`, `lunchmoney-app:8000`, cluster DNS, and public
  HTTP/HTTPS/SSH (see [Agent Isolation](ARCHITECTURE.md#agent-isolation)).

## Verify

```sh
kubectl get externalsecret -n openclaw openclaw
kubectl rollout status -n openclaw deployment/openclaw
kubectl get httproute -n authentik authentik-protected
```

Confirm unauthenticated requests redirect to Authentik, token login and device pairing succeed, and
a provider-backed chat responds.
