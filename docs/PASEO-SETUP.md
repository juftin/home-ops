# Paseo Setup

Paseo runs its daemon and bundled web UI in Kubernetes at `https://paseo.${SECRET_DOMAIN}`.
Google SSO restricts browser access to the admin group, and Paseo requires its own password for
API and WebSocket access. Agents run inside the pod and work on repositories in `/workspace`.
This deployment does not expose a daemon running on your laptop.

For browser, native, or CLI access from other devices, use the private Tailscale endpoint at
`https://paseo.<tailnet-DNS-suffix>`. It requires Tailscale access and the daemon password, without
Google OAuth redirects. Configure the tailnet credentials and DNS suffix before deploying this
configuration; see [Tailscale setup](TAILSCALE-SETUP.md).

## Password

Create a **Login** item named `paseo` in the 1Password **homelab** vault. Set its URL to your
Paseo hostname and add a password field named `PASEO_PASSWORD` containing a strong, nonempty
password. External Secrets copies that field into `paseo-secret`. The pod cannot start until
the Secret exists. Reloader restarts the pod when the password changes.

## Provider Setup

The [official image](https://paseo.sh/docs/docker) includes Paseo and Git, but no agent CLIs.
An init container installs Codex (`@openai/codex`), Claude Code (`@anthropic-ai/claude-code`),
Antigravity (`agy`), the GitHub CLI (`gh`), uv, and Spec Kit (`specify`) into `/home/paseo/.local` before the daemon starts,
and syncs agent configuration from `jufty-bot/dotfiles`.
It runs the [shared installer](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/agent-tools/install-agents.sh)
from the `agent-tools` ConfigMap, also used by OpenClaw. Reloader restarts both deployments
when this ConfigMap changes; each app retains its own tools and credentials on its own PVC.
Every pod start attempts to upgrade all tools to their latest release. If an upgrade fails, a
working installed version is reused; a failed first installation prevents startup. All CLIs must
pass their version checks before Paseo starts. The home PVC and `/home/paseo/.local/bin` in `PATH`
keep the tools available across pod recreation.

Check installation logs and versions:

```bash
kubectl logs -n paseo deployment/paseo -c install-agents
kubectl exec -n paseo deployment/paseo -c app -- codex --version
kubectl exec -n paseo deployment/paseo -c app -- claude --version
kubectl exec -n paseo deployment/paseo -c app -- agy --version
kubectl exec -n paseo deployment/paseo -c app -- gh --version
kubectl exec -n paseo deployment/paseo -c app -- uv --version
kubectl exec -n paseo deployment/paseo -c app -- specify --version
```

Authenticate each provider once inside the running pod as the non-root `paseo` user:

```bash
kubectl exec -it -n paseo deployment/paseo -c app -- codex login --device-auth
kubectl exec -it -n paseo deployment/paseo -c app -- claude
kubectl exec -it -n paseo deployment/paseo -c app -- agy
kubectl exec -it -n paseo deployment/paseo -c app -- gh auth login
```

For Codex, enable device-code login in your ChatGPT security settings if needed, then open the
printed URL and enter the code. See [Codex authentication](https://developers.openai.com/codex/auth/).
For Claude Code, run `claude` to complete the sign-in flow or provide `ANTHROPIC_API_KEY`.
For Antigravity, follow its sign-in prompts; see
[installation and auth](https://www.antigravity.google/docs/cli/install/).
The persistent home includes Codex's `.codex`, Claude's `.claude`, Antigravity's `.gemini`, and
GitHub CLI's `.config/gh` configuration.
Antigravity may require an accessible Linux keyring for Google sign-in; see Google's
[CLI troubleshooting](https://www.antigravity.google/docs/cli/troubleshooting/).
Pick Codex, Claude, or Antigravity in Paseo after signing in; none requires an extra Paseo plugin.
Antigravity supports only Full access in Paseo, with tool calls running without permission prompts.
See [supported providers](https://paseo.sh/docs/supported-providers#antigravity).

Restart the deployment to retry upgrades. Authenticate the GitHub CLI (`gh auth login`) inside the pod
if you need Paseo's PR features.

Clone repositories into `/workspace`, then select them in Paseo. The home volume is 5 GiB and
the workspace volume is 20 GiB, both using `node-local` storage. Back these volumes up: they
are tied to a node and are not replicated. Provider tools and repositories are separate from
your laptop's development environment.

## PVC Sync Errors

An immutable `spec.volumeName` error on `paseo-home` or `paseo-workspace` can occur when ArgoCD
replaces a bound PVC with a manifest that omits its Kubernetes-assigned volume name.
The ApplicationSet uses `ServerSideApply=true` without `Replace=true` to preserve those bindings.
See [ArgoCD sync options](https://argo-cd.readthedocs.io/en/latest/user-guide/sync-options/#server-side-apply).
After merging this configuration, sync `home-ops-root` first, confirm the generated `paseo`
Application's sync options contain `ServerSideApply=true` without `Replace=true`, then retry
the Paseo sync. The existing PVCs and their data are retained.

## Validation and Branch Test

```bash
task lint
task dev:validate
task dev:start
kubectl get externalsecret paseo -n paseo
kubectl get pvc -n paseo
kubectl rollout status deployment/paseo -n paseo
kubectl get ingress paseo -n paseo
```

Open the Paseo hostname, complete Google login via Pomerium, and supply the daemon password when
prompted. Verify the UI connects and can stream a provider session over WebSocket. Test
`/.pomerium/sign_out` on the same hostname. Always finish branch testing with `task dev:stop`,
including when a check fails.

The Cloudflare Tunnel has an explicit Paseo rule before the public wildcard rule, routing to
`pomerium-proxy.pomerium.svc.cluster.local:443`. Pomerium handles the Google OAuth callback at
`https://oauth.${SECRET_DOMAIN}/oauth2/callback` and enforces the `Admins` policy. Relay access is
disabled, so native or CLI clients must also handle SSO authentication to connect through this
public hostname. Use the Tailscale hostname for direct daemon connections on port 443 with SSL
enabled.
