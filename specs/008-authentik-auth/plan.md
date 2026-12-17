# Replace Pomerium with Authentik

The architecture proposal in [PR #297](https://github.com/juftin/home-ops/pull/297) predates the Pomerium deployment. The earlier Flux implementation in [PR #30](https://github.com/juftin/home-ops/pull/30) is a reference for bootstrap only.

1. Deploy Authentik, persistent PostgreSQL, and the Envoy routes with both backend access paths
   enabled. Verify secret sync, database health, Google login, and protected routes through
   the Envoy origin while Cloudflare still uses Pomerium.
2. Switch Cloudflare to Envoy and verify both access tiers, upstream credentials, WebSockets,
   Radar streaming, and failure behavior. The embedded proxy is the only route from Envoy to
   each protected backend. Native OIDC for Grafana and Argo CD is a separate change.
3. Retire Pomerium and its backend allowances while retaining its PVC for rollback. Verify
   reconciliation before removing retained state at the end of the rollback window.

The acceptance matrix and rollout sequence are in [the migration runbook](../../docs/AUTHENTIK-MIGRATION.md).
