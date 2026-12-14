# Camply Setup

[Camply](https://github.com/juftin/camply), the campsite finder ⛺️, runs in Kubernetes at
`https://camply.rocks` as a public web application with automated campsite search
and notification scheduling.

## Credentials (1Password)

Create a **Secure Note** or **Login** item named `camply-home-ops` in the 1Password **homelab** vault:

- **Title**: `camply-home-ops`
- **POSTGRES_PASSWORD**: Strong generated password for the PostgreSQL database
- **CAMPLY_SESSION_SECRET**: Random secret string (at least 32 characters) for session signing
- **CAMPLY_LOGIN_USERNAME**: Username for in-app session login (e.g. `admin` or your personal username)
- **CAMPLY_LOGIN_PASSWORD**: Password for in-app session login

Authentication uses `CAMPLY_AUTH_MODE: session`. Log in with your configured `CAMPLY_LOGIN_USERNAME` and `CAMPLY_LOGIN_PASSWORD`.

External Secrets synchronizes these values into `camply-home-ops` in the `camply` namespace.
Reloader automatically restarts the deployments when secrets change in 1Password.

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
  authentication (session login or open access). The Cloudflare Tunnel routes traffic matching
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
