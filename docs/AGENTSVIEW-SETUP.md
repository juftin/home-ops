# AgentsView Setup

[AgentsView](https://github.com/kenn-io/agentsview) aggregates coding-agent session history,
search, token usage, and costs at `https://agentsview.${SECRET_DOMAIN}` behind Authentik admin
Google SSO and its own bearer token. Using upstream
[PostgreSQL sync](https://github.com/kenn-io/agentsview/blob/main/docs/pg-sync.md), each collector
parses local session files into SQLite and pushes updates to a shared PostgreSQL database.

## Credentials and First Deployment

Create a **Login** item named `agentsview` in the 1Password **homelab** vault with URL
`https://agentsview.${SECRET_DOMAIN}` and these fields:

| Field                   | Purpose                                                    |
| ----------------------- | ---------------------------------------------------------- |
| `POSTGRES_PASSWORD`     | Long random database password shared by trusted collectors |
| `AGENTSVIEW_AUTH_TOKEN` | Separate random bearer token for dashboard/API access      |

ExternalSecrets sync `POSTGRES_PASSWORD` to `agentsview`, `herdr`, `openclaw`, and `t3code`; only
the dashboard receives `AGENTSVIEW_AUTH_TOKEN`.

- **Storage**: `agentsview-db-data-longhorn` (`10Gi`, `longhorn`) for PostgreSQL and
  `agentsview-data-longhorn` (`1Gi`, `longhorn`) for dashboard state. `POSTGRES_PASSWORD`
  initializes fresh volumes only — changing it later also requires updating the PostgreSQL role
  password.
- **Database endpoint**: Exposed privately over Tailscale as
  `agentsview-db.<tailnet-DNS-suffix>:5432` (no public route or NodePort). See
  [Tailscale Setup](TAILSCALE-SETUP.md).
- **Order**: Sync `agentsview` before restarting collector apps; the schema initializes
  automatically.

## Cluster Collectors

Herdr, OpenClaw, and T3 Code each run an `agentsview` sidecar executing
`agentsview pg push --watch --interval 5m` with a dedicated `2Gi` `longhorn` archive PVC. The
app's home volume is mounted read-only at `/sources`; an init container creates `/data/agentsview`
and seeds `config.toml` once (edit it in place and restart, or delete only `config.toml` to reseed
— keep the installation ID and archive intact).

| Source   | Session roots under `/sources`                                                                                |
| -------- | ------------------------------------------------------------------------------------------------------------- |
| Herdr    | `.claude/projects`, `.codex/sessions`, `.gemini`, `.gemini/antigravity-cli`                                   |
| T3 Code  | `.claude/projects`, `.codex/sessions`, `.gemini`, `.t3/userdata/providers/antigravity/<hash>/antigravity-acp` |
| OpenClaw | `.claude/projects`, `.codex/sessions`, `.gemini`, `.gemini/antigravity-cli`, `.openclaw`                      |

Do not clone collector archives between machines: each keeps a persistent installation ID.
Database `CiliumNetworkPolicy` ingress accepts the three cluster collectors (Herdr, OpenClaw,
T3 Code), the dashboard, and the Tailscale proxy for `agentsview-db` on TCP `5432`. Collectors
share one owner credential and must be trusted.

## Enroll a Computer

Install the matching `agentsview` CLI on macOS, Linux, or Windows, join Tailscale, and create
`~/.agentsview/config.toml`:

```toml
local_machine_name = "my-laptop"

[pg]
url = "postgres://agentsview@agentsview-db.<tailnet-DNS-suffix>:5432/agentsview?sslmode=disable"
allow_insecure = true
# Optional: publish only selected projects.
# projects = ["home-ops"]
```

Add the database password to `~/.pgpass` (see
[PostgreSQL passfiles](https://www.postgresql.org/docs/current/libpq-pgpass.html) on Windows),
escaping `:` and `\` with `\`, and restrict permissions:

```text
agentsview-db.<tailnet-DNS-suffix>:5432:agentsview:agentsview:<POSTGRES_PASSWORD>
```

```sh
chmod 600 ~/.pgpass ~/.agentsview/config.toml
agentsview pg push
agentsview pg status
agentsview pg push --watch --interval 5m
```

On macOS/Linux, `agentsview pg service install` installs a per-user background watcher.
`sslmode=disable` is intentional on the encrypted tailnet link. Review project filters before the
first push because session transcripts can contain secrets.

## Verify

```sh
kubectl get externalsecret -n agentsview
kubectl get pods,pvc,svc -n agentsview
kubectl logs -n agentsview deployment/agentsview-app -c app
kubectl logs -n t3code deployment/t3code -c agentsview
kubectl exec -n t3code deployment/t3code -c agentsview -- agentsview pg status
```

Open `https://agentsview.${SECRET_DOMAIN}`, complete Authentik SSO, and enter
`AGENTSVIEW_AUTH_TOKEN`. Confirm both laptop and cluster machine labels appear and check
`/data/agentsview/pg-watch.log` if incremental updates stall.
