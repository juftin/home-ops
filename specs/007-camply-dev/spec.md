# Camply development deployment

- Serve Camply Web at `https://camply.juftin.dev` with its own PostgreSQL, Valkey, and
  Prometheus data and credentials.
- Automatically roll out the latest successful Camply Web `main` image through GitOps.
- Accept Cloudflare Pages login requests from the Camply project and its preview deployments.
- Verify the dev API before switching the Pages preview API origin.

Acceptance requires a healthy public `/api/health` endpoint, Pages-origin session login,
and a GitOps update when the published image digest changes.
