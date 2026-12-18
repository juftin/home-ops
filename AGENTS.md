# AGENTS.md

This is the [juftin/home-ops](https://github.com/juftin/home-ops) repository — a GitOps-driven
Kubernetes homelab on bare metal. ArgoCD continuously reconciles `kubernetes/` from `main`. Talos
Linux is the OS. Secrets are SOPS-encrypted with age. Dependencies are updated by Renovate.

@README.md
@docs/ARCHITECTURE.md
@docs/TASKS.md
@docs/GOOGLE-OAUTH-SETUP.md
@docs/OIDC-TROUBLESHOOTING.md
@docs/GATEWAY-ONBOARDING-CHECKLIST.md
@docs/SECURITYPOLICY-CHANGE-PLAYBOOK.md
@docs/POST-MERGE-VERIFICATION.md

## Environment Setup

Run once after cloning:

```bash
mise install          # install all pinned tools (.mise.toml)
pre-commit install    # install git hooks
```

Gitignored files that must exist locally:

| File                              | How to get it                          |
| --------------------------------- | -------------------------------------- |
| `age.key`                         | Age private key — run `task decrypt`   |
| `kubeconfig`                      | Kubernetes config — run `task decrypt` |
| `talos/clusterconfig/talosconfig` | Run `task talos:generate-config`       |

## Validation — Always Run Before Finishing

Run these in order before considering any task complete:

```bash
task lint           # auto-fixes YAML/Markdown formatting; run until clean (second run always passes)
task dev:validate   # renders ArgoCD app manifests (kustomize + helm + SOPS) — no cluster required
```

## Development Rules

- **Never commit directly to `main`** — pre-commit blocks it; always use a feature branch.
- **Always use a git worktree for feature work** — never `git checkout -b` in the main working tree;
  create a worktree so the main tree stays on `main` and work is fully isolated.
- **Never store plaintext secrets** — all `*.sops.yaml` files must be SOPS-encrypted (`sops --encrypt --in-place <file>`). Never leave decrypted secrets uncommitted.
- **Use persistent device IDs for Talos disks.** Set `installDisk` and `machineDisks[].device` to `/dev/disk/by-id/` paths so boot-time device enumeration cannot change which disk a config targets.
- **Do not use `kubectl apply` to test changes** — ArgoCD will reconcile drift from Git and overwrite
  direct applies. Use the branch testing workflow instead.
- **Always run `task lint` before committing** — `yamlfmt` and `mdformat` auto-fix files in place;
  committing un-formatted files fails CI.
- **Use a single emoji to prefix commit messages** — one emoji followed by a short description,
  matching the repo's commit style. Examples: `🤫 external-secrets`, `🔐 sops`, `📝 README`,
  `🤖 AGENTS.md`, `🧹 renovate`. Pick an emoji that reflects the nature of the change.

## Branch Testing Workflow

Always work in a git worktree to keep the main checkout on `main` and isolate feature branches:

```bash
# Create a worktree for the feature branch under ./worktrees/
task dev:worktree:create NAME=home-ops-my-change
cd worktrees/home-ops-my-change

# edit kubernetes/ manifests
task lint             # auto-fix formatting
task dev:validate     # validate offline
task dev:start        # push branch, patch ArgoCD root + ApplicationSet to branch refs, refresh
task dev:sync         # push additional commits and refresh ArgoCD branch refs
task dev:stop         # ALWAYS run this — restores ArgoCD root + ApplicationSet refs back to main

# Clean up the worktree when done (must be run from outside the worktree)
cd ../..
git worktree remove worktrees/home-ops-my-change
```

> Always run `task dev:stop` when done, even if something went wrong. It restores ArgoCD refs and
> resets reconciliation back to `main`.

## Adding a New App

User-facing apps live under `kubernetes/workloads/apps/<app-name>/` and use a namespace
matching the app name. Infrastructure stays under `kubernetes/workloads/<namespace>/<app-name>/`.
Application structure:

```
kubernetes/workloads/apps/<app-name>/
├── kustomization.yaml  # app resources + helmCharts
├── values.yaml         # Helm values for helmCharts entry
├── externalsecret.yaml # ExternalSecret from 1Password (if needed, see below)
└── *.sops.yaml         # SOPS-encrypted secrets (if needed)
```

Use `kubernetes/workloads/apps/echo/` as a working reference. After adding files:

1. Add or update the app directory under `kubernetes/workloads/apps/<app-name>/`
   (or `kubernetes/workloads/<namespace>/<app-name>/` for infrastructure)
2. Run `task lint` then `task dev:validate`
3. Use `task dev:start` / `task dev:sync` to test on the live cluster; run `task dev:stop` when
   done — **always**, even if something goes wrong
4. Update **`README.md`** — add the app to the `## Apps` or `## Components` section
5. Update **`docs/ARCHITECTURE.md`** — add the app to the namespaces table and any relevant layer description

**If the app is OAuth-protected**:

OAuth-protected apps are fronted by **Pomerium Ingress Controller** (`kubernetes/workloads/network/pomerium/`).
See [App access](docs/APP-ACCESS.md) and [Google OAuth Setup](docs/GOOGLE-OAUTH-SETUP.md).

1. Add an `Ingress` entry (`ingressClassName: pomerium`) in
   `kubernetes/workloads/network/pomerium/ingresses.yaml` labeled `pomerium.io/group: admins` or
   `pomerium.io/group: users` (Kustomize injects the SOPS-encrypted PPL policy from
   `kubernetes/workloads/network/pomerium/groups.sops.yaml` so plaintext emails never appear in Git).
2. Add an explicit hostname entry in
   `kubernetes/workloads/network/cloudflare-tunnel/values.yaml` **before** the wildcard
   `*.${SECRET_DOMAIN}` rule pointing to `https://pomerium-proxy.pomerium.svc.cluster.local:443`
   with `originServerName: oauth.${SECRET_DOMAIN}`.
3. If the app uses a `CiliumNetworkPolicy`, allow ingress from `pomerium-proxy` pods
   (`k8s:io.kubernetes.pod.namespace: pomerium`, `app.kubernetes.io/name: pomerium`,
   `app.kubernetes.io/component: proxy`).

**For app secrets**: prefer `ExternalSecret` + 1Password over committing a new `.sops.yaml`.
See [`docs/SECRETS.md`](docs/SECRETS.md).

## CI — What Runs on Pull Requests

PRs to `main` run repository quality checks:

1. **`Repository Quality`** — runs `task lint` (pre-commit, Actionlint, ShellCheck) on every PR;
   skips only the local `no-commit-to-branch` hook.
2. **`ArgoCD Render Validation`** — runs `task dev:validate:ci` for manifest, renderer, Taskfile,
   workflow, tool pin, or Kubernetes version changes. Uses placeholders without cluster secrets
   and runs strict Kubeconform checks for built-in resources. Custom resources and CRD definitions
   are excluded from schema validation.

Replicate CI locally with `task lint` then `task dev:validate:ci`; use `task dev:validate`
with the real age key for full decryption.

## Gotchas

- **SOPS files are valid YAML with encrypted values** — never `kubectl apply` decrypted versions directly.
- **`task dev:start` / `task dev:sync` patch ArgoCD refs for branch testing** — always run
  `task dev:stop` before considering a PR ready so reconciliation is reset to `main`.
- **`task lint` always fails on `main`** — the `no-commit-to-branch` hook is expected to fail on
  `main`. All other hooks must pass.
- **`yamlfmt` reformats indentation and multiline strings** — do not manually fight its style;
  always let `task lint` normalize files before committing.
- **Worktrees share the `.git` directory but not gitignored files** — `age.key` and `kubeconfig`
  exist only in the main working tree. Use `task dev:worktree:create` to create the worktree and
  symlink these files correctly before running `dev:` tasks.
- **`components/sops` is the only Kustomize component on `main`** — namespace-level
  `kustomization.yaml` files use `../../../components/sops` under `workloads/apps/<app-name>`
  and `../../components/sops` under `workloads/<namespace>`. Do not copy namespace kustomizations
  from feature branches that used `../../components/common`; that directory does not exist on `main`.
- **ExternalDNS Gateway discovery** — `cloudflare-dns` discovers Gateway
  resources using `--gateway-label-filter=home-ops.io/cloudflare-dns=true`. If the label is missing
  from an external Gateway, its DNS records will not be created/updated in Cloudflare.
- **Default auth UX is immediate provider redirect** — protected Pomerium Ingresses initiate Google
  SSO immediately via `https://oauth.${SECRET_DOMAIN}/oauth2/callback`.
- **ServiceAccount tokens from `kubectl create token` go stale** — these JWTs embed the SA's
  current UID. If the SA is deleted and recreated (e.g. after branch testing), any stored token
  becomes invalid. Regenerate with:
  `kubectl create token <sa-name> -n <namespace> --duration=8760h`
- **Use `Login` (not `Server`) type for 1Password items tied to a browser URL** — only `Login`,
  `Password`, and `API Credential` item types support the URL field for autofill. `Server` items
  silently ignore `--url`.

## Debugging Cluster Issues with Radar MCP

Radar runs in namespace `radar` with its built-in MCP server enabled at `/mcp` (see
[docs/RADAR-SETUP.md](docs/RADAR-SETUP.md)). Because the public URL is behind Pomerium Google SSO,
connect locally over `kubectl port-forward`:

```bash
kubectl --kubeconfig kubeconfig port-forward -n radar svc/radar 9280:9280
```

Then connect an MCP client to `http://localhost:9280/mcp` (Streamable HTTP transport, e.g.
`claude mcp add radar --transport http http://localhost:9280/mcp`) or send JSON-RPC `initialize`
and `tools/call` requests directly to `http://127.0.0.1:9280/mcp`.

Recommended diagnostic sequence (read-only):

1. `get_cluster_overview` + `issues` — node/pod health, Argo CD drift, orphaned resources, and
   networking problems.
2. `diagnose` — single round-trip evidence bundle (events, logs, diffs, blockers) for a specific
   failing `Pod`, `Deployment`, `StatefulSet`, `Application`, or `Service`/`Ingress`.
3. `get_rightsizing` (`{"scope": "cluster"}`) + `top_resources` — 7-day Prometheus OOM, limit
   conflict, and CPU/memory sizing analysis.
4. `get_cluster_audit` (`{"severity": "high"}`) — security and reliability posture checks.
5. `get_prometheus_rules` (`{"state": "firing"}`) + `get_events` (`{"type": "Warning"}`) — active
   alerts and recent cluster warnings.

Do not use Radar's write tools (`apply_resource`, `patch_resource`, `delete_resource`) to make
persistent cluster changes — fix the manifests in Git and open a PR instead so Argo CD remains
the source of truth.

## Resources

- [onedr0p/home-ops](https://github.com/onedr0p/home-ops) — reference app implementations
- [kubesearch.dev](https://kubesearch.dev/) — community Kubernetes app configs
