# Camply Setup

[Camply](https://github.com/juftin/camply), the campsite finder ⛺️, runs in Kubernetes at
`https://camply.rocks` as a public web application with automated campsite search
and notification scheduling.

## Development deployment

`https://camply.juftin.dev` serves the independent `camply-dev` Helm release through the
existing Cloudflare Tunnel wildcard and external Envoy Gateway. It has its own PostgreSQL,
Valkey, and Prometheus volumes. External Secrets generates the database password and session
signing key once and stores them in the `camply-dev` Secret in
the `camply-dev` namespace. Keep that Secret with the persistent database during recovery.
The `camply-dev-login` ExternalSecret supplies the session login username and password from
the `CAMPLY_LOGIN_USERNAME` and `CAMPLY_LOGIN_PASSWORD` fields on the `camply-home-ops`
1Password item in the **homelab** vault. Camply used these fields before moving to Auth0.

The development deployment uses Camply Web's unpinned `main` tag. Kubernetes checks
the registry when it starts a container. Publishing a new image does not restart
existing pods. To roll out a later image with its matching migration Job, update
`migrations.revision` in the development values and let Argo CD sync the change.

Cloudflare Pages uses `vars.CAMPLY_API_ORIGIN` in Camply Web's
[`src/frontend/wrangler.jsonc`](https://github.com/juftin/camply-web/blob/main/src/frontend/wrangler.jsonc).
The `https://camply.juftin.dev` binding applies to the main Pages site and PR previews.
The dev origin trusts `camply-81r.pages.dev` and its branch and deployment subdomains.
After deploying to Pages, test `/api/health` and session login from the Pages URL.

## Credentials (1Password)

Create a **Secure Note** or **Login** item named `camply-home-ops` in the 1Password **homelab** vault:

- **Title**: `camply-home-ops`
- **POSTGRES_PASSWORD**: Strong generated password for the PostgreSQL database
- **FIREBASE_CREDENTIALS_JSON**: Firebase service account JSON for the Android push bridge
- **CAMPLY_AUTH0_MANAGEMENT_CLIENT_SECRET**: Client secret for the `Camply Management` Auth0 Machine-to-Machine application (`delete:users`)

External Secrets synchronizes these values into `camply-home-ops` in the `camply` namespace.
Reloader automatically restarts the deployments when secrets change in 1Password.

## Authentication (Auth0)

Authentication uses `CAMPLY_AUTH_MODE: auth0` with `CAMPLY_INVITE_ONLY: "true"`. The public Auth0
SPA settings (`CAMPLY_AUTH0_DOMAIN`, `CAMPLY_AUTH0_AUDIENCE`, `CAMPLY_AUTH0_CLIENT_ID`) are
configured directly in `values.yaml` and served to the frontend via `/api/auth-config`:

- **Custom Domain**: `auth.camply.rocks` (Auth0 tenant `dev-uglxu0enostnf2i6.us.auth0.com`)
- **API Identifier (Audience)**: `https://api.camply.rocks` (RS256, **Allow Offline Access** enabled)
- **SPA Application**: `aMv3RetG52nImpHgChpg0YY5Ufmcn9YY` (**Refresh Token Rotation** and **Reuse Detection** enabled; Allowed Callback URLs `https://camply.rocks/`, `https://camply.rocks`; Allowed Logout URLs `https://camply.rocks`, `https://camply.rocks/`; Allowed Web Origins `https://camply.rocks`)
- **Native Mobile Application**: `hzAXabTcyi4gWS0ISe870Abi0St5XA6D` (`CAMPLY_AUTH0_MOBILE_CLIENT_ID`; Allowed Callback & Logout URLs `com.juftin.camply://auth/callback`; Allowed Origins `https://localhost`, `capacitor://localhost`)
- **Management M2M Application**: `kxhLSh7OTBv2m19djuq5fJw1Q6kcRsCs` (`Camply Management`; authorized for `https://dev-uglxu0enostnf2i6.us.auth0.com/api/v2/` with `delete:users` scope for permanent account deletion; scoped to `backend.env` with `CAMPLY_AUTH0_MANAGEMENT_CLIENT_SECRET` synced from 1Password)
- **Bootstrap Admin**: `CAMPLY_ADMIN_EMAIL` (`juftin@gmail.com`) automatically grants administrator and invited status to the matching verified Auth0 account.

New Auth0 accounts must have a verified email address and require admin approval (`is_invited`) before
creating or managing scans.

## ntfy Notifications

The chart's shared `env` settings configure both the API and notification workers with
`CAMPLY_NTFY_SUBSCRIPTION_URL: https://ntfy.camply.rocks` and
`CAMPLY_NTFY_PUBLISH_URL: http://ntfy.ntfy.svc.cluster.local:8080`.
Subscribers use the public hostname; Camply publishes directly to the internal Kubernetes Service
without credentials. Public publishing remains blocked.

In **Profile**, select **ntfy** and the configured application server. Each user's editable topic
is managed by Camply. Explicit selections of `ntfy.sh` or a custom server use that address for
both publishing and subscribing. See [Camply's ntfy configuration](https://camply.rocks/docs/operations/CONFIGURATION.html#ntfy-notifications).

## Architecture and Components

Camply is deployed using the dedicated `camply-web` Helm chart (`oci://ghcr.io/juftin/charts/camply-web`).
Frontend, API, worker, beat, and migration Job containers use the versioned `ghcr.io/juftin/camply-web` application image:

- **Frontend** (`camply-frontend`): React + Vite single-page application served via Nginx on port `8080`
  with gzip compression and immutable asset caching. `camply serve frontend` locates the bundled UI
  and renders the packaged Nginx configuration. `CAMPLY_BACKEND_URL: http://camply-backend:8000`
  directs its `/api/` proxy to the API Service.
- **Backend API** (`camply-backend`): FastAPI application running under Gunicorn on port `8000` with
  `GZipMiddleware` response compression. Exposes `/api/ping` for dependency-independent liveness and
  `/api/health` for database-verified readiness.
- **Worker** (`camply-worker`): Celery worker consuming tasks from the `celery` queue for campsite
  availability searches. `camply serve worker` defaults to this queue and concurrency 4.
- **Beat** (`camply-beat`): Singleton scheduler running `camply serve beat --sync-providers` with `Recreate`
  strategy, enqueuing an initial provider catalog sync before starting periodic schedules.
- **Database** (`camply-postgresql`): PostgreSQL 17 attached to persistent volume claim `camply-db-data-longhorn` (10Gi `longhorn`, 3 replicas across nodes).
- **Cache/Broker** (`camply-valkey`): Valkey instance serving as Celery message broker and result backend, attached to `camply-valkey-data-longhorn` (2Gi `longhorn`).
- **Monitoring** (`camply-prometheus`): Isolated Prometheus instance attached to `camply-prometheus-data-longhorn` (5Gi `longhorn`), scraping backend and worker metrics to power Camply's built-in Admin Trends dashboard.

The three volume claims (`camply-db-data-longhorn`, `camply-valkey-data-longhorn`, and `camply-prometheus-data-longhorn`) are declared statically in `pvc.yaml` with `argocd.argoproj.io/sync-options: Prune=false` and `helm.sh/resource-policy: keep` so that ArgoCD automated pruning never destroys application state across chart updates. All three volumes inherit Longhorn's `default` recurring snapshot schedule (`snapshot-6h`, `snapshot-daily`, and `snapshot-cleanup` in `longhorn-system`).

### Migrating PVCs from `node-local` to Longhorn

Because Kubernetes `PersistentVolumeClaim.spec.storageClassName` is immutable, migrating from the original `node-local` claims (`camply-db-data`, `camply-valkey-data`, `camply-prometheus-data`) uses new `-longhorn` PVC names. Before switching `values.yaml` (or before merging to `main`):

1. Pre-provision the three `-longhorn` PVCs in `camply` (from `kubernetes/workloads/apps/camply/pvc.yaml`) before merging `values.yaml`. Because `longhorn` uses `volumeBindingMode: Immediate`, Longhorn binds all three claims across nodes without interrupting the running `node-local` pods.
2. Back up PostgreSQL cleanly (`kubectl exec -n camply deploy/camply-postgresql -- pg_dumpall -U camply > camply-pg.sql`), temporarily disable ArgoCD auto-sync on `camply` (otherwise `selfHeal: true` will scale Deployments back up), pause the Camply Deployments (`camply-backend`, `camply-worker`, `camply-beat`, `camply-postgresql`, `camply-valkey`, `camply-prometheus`), and copy the data from `camply-db-data`, `camply-valkey-data`, and `camply-prometheus-data` into `camply-db-data-longhorn`, `camply-valkey-data-longhorn`, and `camply-prometheus-data-longhorn`.
3. Re-enable auto-sync and merge/sync `camply` in ArgoCD so `values.yaml` mounts the `-longhorn` claims (`Prune=false` preserves the original `node-local` PVCs until you verify everything and delete them manually; they will show as Orphaned Resources in ArgoCD until deleted).

## Migration Startup Barrier

A release-specific Kubernetes Job (`camply-migrate-<hash>`) runs Alembic migrations with database checkpointing in the `camply_helm_migrations` table.
Backend, worker, and beat pods mount credentials only inside their `wait-for-migrations` init containers using a scoped `camply-migration-wait` ServiceAccount and Role:

- The init container watches the specific release migration Job until its `Complete=True` condition succeeds.
- Worker and beat init containers additionally verify PostgreSQL and Valkey TCP connectivity and the API's `/api/health` endpoint.
- Database checkpoints allow rollbacks without rerunning older Alembic revisions against newer schemas, and avoid needing ArgoCD sync waves.

## Health checks

Frontend and backend use native Kubernetes HTTP probes. Worker and beat use matching `camply serve healthcheck <role>` commands as exec probes:

| Role     | Probe type | Kubernetes probe                              | What it verifies                                                                   |
| -------- | ---------- | --------------------------------------------- | ---------------------------------------------------------------------------------- |
| Frontend | HTTP       | HTTP GET `/healthz` on port `8080`            | Nginx responds on the pod IP, independently of the API upstream                    |
| Backend  | HTTP       | HTTP GET `/api/ping` on port `8000`           | Liveness probe; verifies API process responds without dependency latency           |
| Backend  | HTTP       | HTTP GET `/api/health` on port `8000`         | Startup & readiness probe; verifies database connectivity within a 2-second budget |
| Worker   | Exec       | `camply serve healthcheck worker --timeout 5` | Directed Celery ping to this pod's `celery@<hostname>` node through Valkey         |
| Beat     | Exec       | `camply serve healthcheck beat`               | Heartbeat loop marker freshness (`/tmp/camply-beat-health.json`) from a live PID   |

PostgreSQL and Valkey keep their native health checks (`pg_isready` and `valkey-cli ping`).

## Shutdown

Application pods have a 60-second termination grace period. Python roles receive Kubernetes'
default SIGTERM. The frontend's pre-stop hook sends SIGQUIT to Nginx and waits for it to exit,
allowing graceful connection draining before Kubernetes sends SIGTERM.

## Ingress and Access

- **Public Route**: Exposes `camply.rocks` through Cloudflare Tunnel and the `envoy-external`
  Gateway. Public traffic reaches the application directly, using Camply's application-level
  Auth0 authentication with invite-only access. The Cloudflare Tunnel routes traffic matching
  `*.${SECRET_DOMAIN}` directly to `envoy-external`.
- The HTTPRoute directs `/api` traffic to `camply-backend:8000` and all other traffic (`/`) to `camply-frontend:8080`.

The `camply-rocks-production` Certificate uses the `letsencrypt-production` ClusterIssuer.
Its Cloudflare API token (`cert-manager-secret`, key `api-token`, in `cert-manager`) needs
`Zone:DNS:Edit` and `Zone:Zone:Read` permissions for the `camply.rocks` zone. A pending DNS
challenge reporting `Found no Zones for domain _acme-challenge.camply.rocks` means the zone
or the token's access to it needs checking.

Gateway TLS and HTTPRoute parent-reference defaults are declared in manifests rather than
ignored in the ApplicationSet. With `RespectIgnoreDifferences=true`, ignoring fields inside
a custom resource's arrays can also prevent listener and parent-reference updates from
being applied, leaving an application OutOfSync after a successful sync.

## Abuse Prevention and Resilience

Production (`camply`) and development (`camply-dev`) run `camply-web` **2.62.0** with layered
protections aligned to the `Cloudflare Tunnel -> envoy-external -> Camply` path:

- **Trusted proxy mode**: Both environments set `CAMPLY_TRUSTED_PROXY_MODE: cloudflare` so
  rate limits, password sessions, push-bridge registration, and `/api/location` derive visitor
  IPs from `CF-Connecting-IP` (falling back to rightmost untrusted `X-Forwarded-For`) only
  when forwarded from trusted cluster CIDRs (`10.42.0.0/16` via `envoy-external`).
- **Split Valkey topology (production)**: `camply-valkey` runs with `--maxmemory 256mb` and
  `--maxmemory-policy noeviction` for Celery queues, distributed locks, push-bridge
  subscriptions, and API rate-limit counters. A stateless `camply-cache-valkey` Deployment
  (`cache-valkey.yaml`) runs with `--maxmemory 128mb`, `--maxmemory-policy volatile-lfu`, and
  persistence disabled, wired via `CAMPLY_CACHE_VALKEY_URL` on backend, worker, and beat so
  cache pressure cannot evict critical state and catalog syncs bump the cache epoch on the
  ephemeral instance.
- **Envoy Gateway policy**: `trafficpolicy.yaml` attaches `BackendTrafficPolicy`
  `camply-api-protection` to `HTTPRoute/camply-app` using `mergeType: StrategicMerge` so it
  inherits compression, retries, and keepalive from the Gateway-wide `envoy` policy while
  adding circuit breakers, a 30s HTTP request timeout, and aggregate `:path` local ceilings
  on `/api/*`, `/api/request-access`, and `/api/login`.
- **Database statement timeout**: `backend.env` sets `CAMPLY_DB_STATEMENT_TIMEOUT_MS: "10000"`
  on API connections in both environments. Workers and beat remain `"0"` via chart defaults,
  and Alembic migrations disable `statement_timeout` automatically.
- **Metrics and alerts**: `vmServiceScrape.enabled: true` exposes backend and worker metrics
  to the cluster VictoriaMetrics stack. `prometheusrule.yaml` defines `CamplyRateLimitValkeyFallback`
  (fires when rate limiting degrades to halved per-worker memory limits) and
  `CamplyHighRateLimitRejections` (sustained HTTP `429` bursts).

### Cloudflare dashboard checklist (manual)

Cloudflare zone rules live outside GitOps. Configure them on the `camply.rocks` zone:

1. Enable **Managed Rules** and **Bot Fight Mode**, and exempt `/api/push/v1/push/*` from
   browser bot challenges so self-hosted Camply instances can deliver VAPID-signed pushes.
2. Add an optional **Cache Rule** honoring origin `Cache-Control: public, ...` on anonymous
   `GET`/`HEAD` requests to `/api/search*`, `/api/campground/*`, `/api/rec-area/*`,
   `/api/providers`, and `/api/offerings*`.
3. Add optional **Rate Limiting Rules** for `POST /api/request-access`, `POST /api/login*`,
   `POST /api/push/v1/register`, and high-rate anonymous `/api/search*` bursts.
