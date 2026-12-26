# Authentication

[Authentik](https://goauthentik.io/) fronts protected cluster endpoints with Google SSO and
enforces fail-closed authorization policies defined in
[`blueprint.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/auth/authentik/blueprint.yaml).

Cloudflare Tunnel's wildcard rule sends `*.${SECRET_DOMAIN}` traffic to `envoy-external`, which
routes `auth.${SECRET_DOMAIN}` (`HTTPRoute/authentik`) and every protected hostname
(`HTTPRoute/authentik-protected`) to `authentik-server:80`. Authentik's embedded proxy outpost
validates the user's Google session and group policy before forwarding to the backend Service.
Backend apps keep their own authentication (tokens, pairing, or login) behind SSO.

## Protected Hostnames

| App        | Hostname                    | Policy         | Backend Service                                              |
| ---------- | --------------------------- | -------------- | ------------------------------------------------------------ |
| AgentsView | `agentsview.${SECRET_DOMAIN}` | `admin-access` | `agentsview-app.agentsview.svc.cluster.local:8080`           |
| Herdr      | `herdr.${SECRET_DOMAIN}`      | `admin-access` | `herdr.herdr.svc.cluster.local:7317`                         |
| OpenClaw   | `openclaw.${SECRET_DOMAIN}`   | `admin-access` | `openclaw.openclaw.svc.cluster.local:18789`                  |
| T3 Code    | `t3code.${SECRET_DOMAIN}`     | `admin-access` | `t3code.t3code.svc.cluster.local:3773`                       |
| Workspace  | `workspace.${SECRET_DOMAIN}`  | `admin-access` | `workspace.workspace.svc.cluster.local:8080`                 |
| Argo CD    | `argocd.${SECRET_DOMAIN}`     | `admin-access` | `argocd-server.argocd.svc.cluster.local:80`                  |
| Radar      | `radar.${SECRET_DOMAIN}`      | `admin-access` | `radar.radar.svc.cluster.local:9280`                         |
| Longhorn   | `longhorn.${SECRET_DOMAIN}`   | `admin-access` | `longhorn-frontend.longhorn-system.svc.cluster.local:80`     |
| Grafana    | `grafana.${SECRET_DOMAIN}`    | `user-access`  | `victoria-metrics-k8s-stack-grafana.observability.svc.cluster.local:80` |

`admin-access` checks `GOOGLE_ADMIN_EMAILS`; `user-access` checks the union of
`GOOGLE_ADMIN_EMAILS` and `GOOGLE_USER_EMAILS`. Unapproved or unverified Google accounts are denied
at both enrollment and authentication. Browser sign-in uses Google only; if Authentik is
unavailable, protected endpoints fail closed through Envoy.

## Initial Setup

### 1. Google OAuth Client

In [Google Cloud Console](https://console.cloud.google.com/apis/credentials), create a **Web
application** OAuth client with this exact authorized redirect URI (trailing slash required):

```text
https://auth.<your-domain>/source/oauth/callback/google/
```

### 2. 1Password Item

Create an item named `authentik` in the **homelab** vault with these fields:

| Field                                 | Purpose                                                                 |
| ------------------------------------- | ----------------------------------------------------------------------- |
| `AUTHENTIK_SECRET_KEY`                | Durable random signing secret — back this up with the database          |
| `AUTHENTIK_BOOTSTRAP_PASSWORD`        | Local `akadmin` break-glass password                                    |
| `GOOGLE_CLIENT_ID`                    | Google OAuth Web client ID                                              |
| `GOOGLE_CLIENT_SECRET`                | Google OAuth Web client secret                                          |
| `GOOGLE_ADMIN_EMAILS`                 | Comma-separated Google emails allowed on admin apps                     |
| `GOOGLE_USER_EMAILS`                  | Comma-separated Google emails allowed on Grafana (may be blank)         |
| `AUTHENTIK_POSTGRESQL_ADMIN_PASSWORD` | Synced into `authentik-db` (`postgres-password`)                        |
| `AUTHENTIK_POSTGRESQL__PASSWORD`      | Synced into `authentik-db` (`authentik-password`)                       |

`ExternalSecret/authentik-env` merges the signing key, bootstrap password, Google credentials, and
allowlists into `authentik-env`. Authentik connects to the CloudNativePG cluster
`authentik-cnpg-rw`, and `ExternalSecret/authentik-cnpg-password` reads
`AUTHENTIK_POSTGRESQL__PASSWORD` from the CNPG-generated `authentik-cnpg-app` Secret via the
namespaced `SecretStore/cnpg-kubernetes`. See
[CloudNativePG (PostgreSQL)](STORAGE-AND-BACKUPS.md#cloudnativepg-postgresql) for backups and
recovery.

## Managing Access

1. Update `GOOGLE_ADMIN_EMAILS` or `GOOGLE_USER_EMAILS` in the `authentik` 1Password item.
2. Force an immediate sync (Reloader restarts `authentik-server` and `authentik-worker` when
   `authentik-env` changes):

   ```sh
   kubectl annotate externalsecret -n authentik authentik-env \
     force-sync="$(date +%s)" --overwrite
   ```

3. For immediate revocation, remove the user from 1Password, force-sync above, and revoke their
   active sessions in the Authentik Admin UI (plus any app-level sessions or tokens).

To protect a new app with Authentik, follow [App Access](APP-ACCESS.md#google-sso-authentik).

## Break-Glass Recovery (`akadmin`)

The local `akadmin` account administers Authentik only; it does not grant access to Google-protected
apps by default.

- **Generate a 10-minute recovery link** (when public ingress works but Google SSO does not):

  ```sh
  kubectl -n authentik exec -it deployment/authentik-worker -c worker -- \
    ak create_recovery_key 10 akadmin
  ```

  Treat the printed link like a password.

- **Direct port-forward** (when Cloudflare Tunnel or Envoy is unreachable from the LAN):

  ```sh
  kubectl -n authentik port-forward svc/authentik-server 9000:9000
  ```

  Open `http://localhost:9000/if/flow/default-authentication-flow/` and sign in as `akadmin` using
  `AUTHENTIK_BOOTSTRAP_PASSWORD` from 1Password. Rotate the password after use.

## Troubleshooting

Start with status and logs:

```sh
kubectl get pods,pdb,httproute,externalsecret,cluster -n authentik
kubectl logs -n authentik deployment/authentik-server --tail=100
```

| Symptom                        | Check / Fix                                                                                                                                                                                                                                                                 |
| ------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `404` on protected hostname    | Confirm the hostname is listed in `protected-httproute.yaml` and has a matching `ProxyProvider`, `Application`, and embedded outpost entry in `blueprint.yaml`.                                                                                                             |
| Google callback or login error | Confirm the Google Cloud redirect URI is `https://auth.<your-domain>/source/oauth/callback/google/` (with trailing slash) and `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` match `authentik-env`.                                                                            |
| Enrollment denied or `403`     | Confirm the account's verified Google email is listed in `GOOGLE_ADMIN_EMAILS` (or `GOOGLE_USER_EMAILS` for Grafana) in 1Password and that `authentik-env` synced cleanly.                                                                                                  |
| `502` or upstream timeout      | Verify egress in [`authentik/networkpolicy.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/auth/authentik/networkpolicy.yaml) (`authentik-proxy-upstreams`) and target app ingress from `k8s:io.kubernetes.pod.namespace: authentik`, `app.kubernetes.io/name: authentik`, `app.kubernetes.io/component: server`. |
| Database unhealthy             | Run `kubectl -n authentik get cluster authentik-cnpg` and inspect CNPG pod logs; see [Storage, Backups & DR](STORAGE-AND-BACKUPS.md#cloudnativepg-postgresql).                                                                                                              |

See [Authentik's Google OAuth docs](https://docs.goauthentik.io/users-sources/sources/social-logins/google/cloud/)
and [embedded outpost docs](https://docs.goauthentik.io/add-secure-apps/outposts/embedded/) for
upstream details.
