# Authentik identity and access

[PR #297](https://github.com/juftin/home-ops/pull/297) proposed Authentik with Google federation,
a centralized app portal, and native OIDC for apps that support it. This revision targets the
current Pomerium deployment and its existing access tiers.

- Approved Google accounts can sign in to Authentik. Unapproved accounts cannot enroll or sign in.
- The existing eight protected hostnames keep their current access tiers. Admins can access all
  eight apps. Users can access Grafana.
- Envoy has a single upstream for protected hostnames, the Authentik embedded proxy. Failure of
  the proxy must prevent access to those apps through the Gateway.
- Application credentials, authenticated WebSockets, Radar SSE, private Tailscale access, and
  the Argo CD webhook keep their existing behavior.
- Authentik runs with persistent PostgreSQL. Google credentials and account lists live in 1Password.
- Pomerium is retired after validation. Native OIDC for Grafana and Argo CD is a follow-up.

Use the [migration plan](plan.md) and [acceptance matrix](../../docs/AUTHENTIK-MIGRATION.md).
