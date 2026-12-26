# Camply Setup

[Camply](https://github.com/juftin/camply), the campsite finder, runs in production at
`https://camply.rocks` via the `camply-web` Helm chart (`oci://ghcr.io/juftin/charts/camply-web`).

## Development deployment

`https://camply.juftin.dev` runs an independent `camply-dev` release on `envoy-external` with its
own `longhorn` PVCs (`5Gi` PostgreSQL, `1Gi` Valkey, `2Gi` VictoriaMetrics):

- `ExternalSecret/camply-dev` generates the DB password and session signing key once (preserve it
  alongside the database during recovery).
- `ExternalSecret/camply-dev-login` syncs `CAMPLY_LOGIN_USERNAME` and `CAMPLY_LOGIN_PASSWORD` from
  the `camply-home-ops` 1Password item in the **homelab** vault.
- Cloudflare Pages binds `vars.CAMPLY_API_ORIGIN` in
  [`src/frontend/wrangler.jsonc`](https://github.com/juftin/camply-web/blob/main/src/frontend/wrangler.jsonc)
  to `https://camply.juftin.dev`; CORS trusts `camply-81r.pages.dev` and its preview subdomains.
- Renovate tracks the `latest` digest from Camply Web `main`. After syncing, verify `/api/health`
  and session login from the Pages URL.

## Credentials (1Password)

Create a **Secure Note** or **Login** item named `camply-home-ops` in the **homelab** vault:

| Field                                   | Purpose                                                                        |
| --------------------------------------- | ------------------------------------------------------------------------------ |
| `POSTGRES_PASSWORD`                     | Synced into `camply-home-ops` (legacy/dev reference; prod uses CNPG secret)    |
| `FIREBASE_CREDENTIALS_JSON`             | Firebase service account JSON for the Android push bridge (`credentials.json`) |
| `CAMPLY_AUTH0_MANAGEMENT_CLIENT_SECRET` | Auth0 `Camply Management` M2M client secret (`delete:users`)                   |
| `CAMPLY_SENTRY_DSN`                     | Backend API Sentry DSN                                                         |
| `CAMPLY_FRONTEND_SENTRY_DSN`            | Frontend Sentry DSN                                                            |
| `CAMPLY_WORKER_SENTRY_DSN`              | Celery worker and beat Sentry DSN                                              |

Production PostgreSQL credentials come from the CloudNativePG-generated `camply-cnpg-app` Secret
via `ExternalSecret/camply-cnpg-db` (`SecretStore/cnpg-kubernetes`). Reloader restarts deployments
when Secrets change.

## Authentication (Auth0)

Production sets `CAMPLY_AUTH_MODE: auth0` and `CAMPLY_INVITE_ONLY: "true"`:

- **Custom domain**: `auth.camply.rocks` (tenant `dev-uglxu0enostnf2i6.us.auth0.com`)
- **API audience**: `https://api.camply.rocks` (RS256, **Allow Offline Access** enabled)
- **SPA client**: `aMv3RetG52nImpHgChpg0YY5Ufmcn9YY` (refresh token rotation & reuse detection;
  callback/logout/origin `https://camply.rocks`)
- **Native mobile client**: `hzAXabTcyi4gWS0ISe870Abi0St5XA6D` (callback
  `https://camply.rocks/auth/callback`)
- **Management M2M client**: `kxhLSh7OTBv2m19djuq5fJw1Q6kcRsCs` (`delete:users` scope)
- **Bootstrap admin**: `CAMPLY_ADMIN_EMAIL` grants admin + invited status to the verified account.

## ntfy Notifications

Shared `env` settings configure `CAMPLY_NTFY_SUBSCRIPTION_URL: https://ntfy.camply.rocks` and
`CAMPLY_NTFY_PUBLISH_URL: http://ntfy.ntfy.svc.cluster.local:8080`, so Camply publishes over the
internal ClusterIP Service without credentials while subscribers use the read-only public endpoint.
See [Camply's ntfy docs](https://camply.rocks/docs/operations/CONFIGURATION.html#ntfy-notifications).

## Architecture and Components

- **Frontend** (`camply-frontend`, 2 replicas + PDB + node spread): React + Vite SPA served by
  Nginx on port `8080`, proxying `/api/` to `camply-backend:8000`.
- **Backend API** (`camply-backend`, 2 replicas + PDB + node spread, `maxUnavailable: 0`): FastAPI
  under Gunicorn on port `8000`.
- **Worker** (`camply-worker`, 2 replicas + PDB + node spread, `180s` grace period): Celery
  worker consuming the `celery` queue.
- **Beat** (`camply-beat`, 1 replica `Recreate`): Celery beat scheduler running
  `camply serve beat --sync-providers`.
- **Database** (`camply-cnpg-rw`): 3-instance CloudNativePG cluster (`10Gi` `longhorn-cnpg-local`)
  with synchronous quorum replication, daily CSI snapshots, and 6-hour Barman Cloud backups + WAL
  archiving to SeaweedFS. See
  [CloudNativePG (PostgreSQL)](STORAGE-AND-BACKUPS.md#cloudnativepg-postgresql).
- **Cache/Broker** (`camply-valkey`): Valkey on `camply-valkey-data-longhorn` (`2Gi`, `longhorn`).
- **Monitoring** (`camply-victoria-metrics`): VictoriaMetrics on
  `camply-victoria-metrics-data-longhorn` (`5Gi`, `longhorn`) powering Admin Trends.

Static PVCs use `argocd.argoproj.io/sync-options: Prune=false` and `helm.sh/resource-policy: keep`
so chart updates never prune data.

## Migration Startup Barrier

A release-scoped Job (`camply-migrate-<hash>`) runs Alembic migrations with checkpointing in
`camply_helm_migrations`. Backend, worker, and beat `wait-for-migrations` init containers watch the
Job for `Complete=True` (using a scoped `camply-migration-wait` ServiceAccount/Role); worker and
beat also check PostgreSQL, Valkey, and `/api/health`.

## Health Checks & Shutdown

| Role     | Probe type | Check                                         | Purpose                                     |
| -------- | ---------- | --------------------------------------------- | ------------------------------------------- |
| Frontend | HTTP       | `GET /healthz` on `:8080`                     | Nginx liveness, independent of API          |
| Backend  | HTTP       | `GET /api/ping` on `:8000`                    | Process liveness                            |
| Backend  | HTTP       | `GET /api/health` on `:8000`                  | DB-verified startup & readiness (2s budget) |
| Worker   | Exec       | `camply serve healthcheck worker --timeout 5` | Directed Celery ping via Valkey             |
| Beat     | Exec       | `camply serve healthcheck beat`               | Fresh heartbeat file from a live PID        |

App pods use a 60s termination grace period (180s for workers); the frontend pre-stop hook sends
`SIGQUIT` to drain Nginx connections before `SIGTERM`.

## Ingress & TLS

`camply.rocks` routes through Cloudflare Tunnel and `envoy-external`'s `camply-https` listener
(`/api` -> `camply-backend:8000`, `/` -> `camply-frontend:8080`). Certificate
`camply-rocks-production` uses `letsencrypt-production`; the Cloudflare API token in
`cert-manager/cert-manager-secret` needs `Zone:DNS:Edit` and `Zone:Zone:Read` on `camply.rocks`.
