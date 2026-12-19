# Authentik migration

Authentik replaces Pomerium for the eight existing Google SSO hostnames. Cloudflare Tunnel sends
them to `envoy-external`, which sends them to Authentik's embedded proxy. The proxy connects to
the application Services only after authorization. It preserves application-level authentication
and leaves private Tailscale routes and the Argo CD webhook on their existing paths.

## Prepare Google and 1Password

1. Create a Google OAuth **Web application** client in the intended Google Cloud project. Register
   `https://auth.<your-domain>/source/oauth/callback/google/` as its authorized redirect URI,
   including the trailing slash. Keep the Pomerium client available for rollback.

2. Create a 1Password item named `authentik` in the vault used by the `onepassword` ClusterSecretStore.
   Add these fields.

   | Field                                 | Value                                                                   |
   | ------------------------------------- | ----------------------------------------------------------------------- |
   | `AUTHENTIK_SECRET_KEY`                | A durable, randomly generated signing secret                            |
   | `AUTHENTIK_BOOTSTRAP_PASSWORD`        | The initial password for the local `akadmin` recovery account           |
   | `AUTHENTIK_POSTGRESQL_ADMIN_PASSWORD` | A random password for the PostgreSQL bootstrap administrator            |
   | `AUTHENTIK_POSTGRESQL__PASSWORD`      | A randomly generated database password                                  |
   | `GOOGLE_CLIENT_ID`                    | The Google web client ID                                                |
   | `GOOGLE_CLIENT_SECRET`                | The Google web client secret                                            |
   | `GOOGLE_ADMIN_EMAILS`                 | Comma-separated Google addresses approved for administrator apps        |
   | `GOOGLE_USER_EMAILS`                  | Comma-separated Google addresses approved for Grafana, or a blank field |

   Copy the existing Pomerium access lists within your secret-management workflow. Enter only
   Google accounts you intend to authorize. Authentik checks the verified Google address on sign-in.
   Its application policies check the same allowlists again at authorization. Browser sign-in
   uses Google only. Protected apps start Google sign-in automatically. The Authentik homepage
   presents a Home Ops sign-in button for direct visits. If Google sign-in is unavailable, an
   operator with cluster access can generate
   a ten-minute recovery link for the local `akadmin` account:

   ```bash
   kubectl -n authentik exec -it deployment/authentik-worker -c worker -- ak create_recovery_key 10 akadmin
   ```

   Treat the link like a credential. The local recovery account can administer Authentik and has no
   Google-protected app access by default.

## Preflight and cutover

Use the three Git revisions independently. Open a separate PR for each phase from the current
`main` and cherry-pick only the tip commit of its corresponding rollout branch. Wait for
reconciliation and the phase's checks before advancing.

1. **Preflight** (`authentik-preflight`) deploys Authentik, both Envoy routes, and dual backend
   network allowances. Cloudflare still sends the protected hostnames to Pomerium. Check both
   ExternalSecrets, the bound PostgreSQL claim, Authentik server and worker readiness, and the
   **Home Ops access** blueprint in the admin UI. Test approved and denied Google sign-in
   through `auth.<your-domain>`, and confirm the cluster recovery procedure. To exercise the protected
   routes before switching Cloudflare, use an authorized LAN client with a temporary resolver
   override for the protected hostnames pointing to the Envoy external listener. Leave the
   Authentik and Google login hostnames on normal DNS. Check the routes and access matrix.

2. **Cutover** (`authentik-cutover`) changes the Cloudflare Tunnel entries for the eight protected
   hosts to use its existing Envoy wildcard rule. Verify the same matrix through ordinary public
   DNS. Pomerium and both sets of backend allowances stay in place for rollback.

3. **Retirement** (`authentik-retire-pomerium`) removes Pomerium and its access to the backends
   after the cutover is accepted. Argo CD retains the annotated `pomerium` namespace and
   `pomerium-data` claim.
   Record a recoverable backup before retirement and retain the old Google OAuth client
   and PVC through the rollback window. Back up Authentik's database and retain its signing secret.

   The HA Phase 4 retirement PR recreates this step on current `main` as a retention-only
   `pomerium` Application (namespace plus both data claims, `Prune=false`): workload, Ingresses,
   proxy Service, the `oauth` tunnel rule, and backend `CiliumNetworkPolicy` allows are removed.
   Do not merge it until the cutover above is accepted, an Authentik database backup is recorded,
   and the access matrix passes — reverting it restores Pomerium against the retained claims.

| Access or behavior                     | Expected result                                                                                |
| -------------------------------------- | ---------------------------------------------------------------------------------------------- |
| Signed out on every protected hostname | Authentik sign-in, with a return to the original path after success                            |
| Approved admin                         | AgentsView, Herdr, OpenClaw, T3 Code, Workspace, Argo CD, Radar, and Grafana                   |
| Approved user                          | Grafana only                                                                                   |
| Unapproved Google account              | Enrollment denied                                                                              |
| Authentik unavailable                  | Apps cannot be reached through Envoy                                                           |
| Application behavior                   | Existing app login and tokens, WebSockets for interactive apps, and Radar SSE continue to work |
| Other ingress                          | Public sites, Tailscale, and the Argo CD webhook continue working                              |

If a cutover check fails before retirement, revert the tunnel cutover commit and wait for
Cloudflare to reconcile. After retirement, revert the retirement commit first, then wait for
Pomerium readiness and its reuse of the retained claim before reverting the tunnel cutover.
Leave Authentik's database available for diagnosis. To revoke a user's access, update the
1Password list and revoke the user's existing Authentik and application sessions.

## Rotate PostgreSQL credentials

PostgreSQL reads initialization passwords only when it creates the database. Treat password
rotation as a coordinated maintenance operation. Connect to the running primary with a secure
password prompt, run `\password authentik` in `psql`, and update
`AUTHENTIK_POSTGRESQL__PASSWORD` in 1Password with the same value. Refresh both ExternalSecrets
and verify the Reloader restarts and the Authentik readiness checks. Coordinate the live role
change with the Secret update to limit failed connections during the short mismatch window.

The administrative role uses the separate `AUTHENTIK_POSTGRESQL_ADMIN_PASSWORD` field.
Rotate it with `\password postgres` and update only that field. Preserve the Authentik signing
key with the database backup. Change local recovery credentials through Authentik after bootstrap.

See [Authentik's Google OAuth setup](https://docs.goauthentik.io/users-sources/sources/social-logins/google/cloud/)
and [embedded outpost documentation](https://docs.goauthentik.io/add-secure-apps/outposts/embedded/).
