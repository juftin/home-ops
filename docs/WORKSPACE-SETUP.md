# Workspace

Open `https://workspace.${SECRET_DOMAIN}` and sign in with an account in Authentik's
`admin-access` group. Embedded apps use Muximux fragment UUIDs (`/#<uuid>`) and proxy prefixes
(`/proxy/<uuid>/`). Workspace runs with `RollingUpdate` and has no persistent volume.

| App        | Workspace UUID                         |
| ---------- | -------------------------------------- |
| T3 Code    | `f6f7d87a-4dff-45c5-86c8-35e635f93e00` |
| AgentsView | `de512f07-2eb4-411b-953b-8eb5f2a50eb1` |
| Argo CD    | `783692ad-db5b-4fb7-a869-5ff7da1386b2` |
| Radar      | `8eeae712-bf0f-4d3c-ac34-fb8388865590` |
| OpenClaw   | `afbc2b4d-2887-4a2d-a534-1d57bf6504bc` |
| Rex        | `da7d0f62-2984-487c-8ad6-6e8c5f92bfa7` |

Press `F` (or choose **Toggle Fullscreen** in the command palette) to fill the browser window with
the selected app. The Rex tile opens the [Rex connection guide](REX-SETUP.md#enroll-and-connect)
in a new tab for native clients on your tailnet.

## First-Visit App Authentication

Workspace serves embedded apps under a different browser origin than their direct hostnames, so
each app's own session must be established once inside Workspace:

- **T3 Code**: Generate a pairing token and paste it into T3 Code's pairing form:

  ```sh
  kubectl exec -n t3code deployment/t3code -c app -- t3 auth pairing create --label workspace
  ```

- **AgentsView**: Enter the bearer token from 1Password
  ([credentials](AGENTSVIEW-SETUP.md#credentials-and-first-deployment)).

- **Argo CD**: Sign in with Argo CD's local username/password (Google OAuth callback targets the
  direct `argocd.${SECRET_DOMAIN}` hostname).

- **OpenClaw**: Enter the gateway token and approve the browser request
  ([device approval](OPENCLAW-SETUP.md#provider-setup-and-browser-pairing)).

## Add a Service

The entire switcher is gated by Authentik `admin-access`; only embed admin-appropriate services.

1. Add a UUIDv4 `name`, ClusterIP Service `url`, `open_mode: iframe`, and `proxy: true` in
   [`workspace/config.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/workspace/config.yaml).
2. Add the icon file under
   [`workspace/icons/`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/workspace/icons/README.md),
   map it to `<uuid>.png` in the `workspace-icons` ConfigMap generator, and set `icon.type: custom`
   and `icon.file: <uuid>.png`.
3. Add egress for the Service port in
   [`workspace/networkpolicy.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/workspace/networkpolicy.yaml)
   and allow ingress from `workspace` in the target app's `CiliumNetworkPolicy`.

After sync, verify iframe loading, WebSockets (T3 Code, OpenClaw), and fullscreen; unauthenticated
requests should redirect to Authentik, and non-admin accounts should receive HTTP 403.
