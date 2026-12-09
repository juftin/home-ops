# Workspace

Open `https://workspace.<domain>` and sign in with an account in the Pomerium `Admins` group.
Embedded apps use the UUID in the page fragment (`/#<uuid>`) and iframe proxy prefix (`/proxy/<uuid>/`).

| App        | Workspace UUID                         |
| ---------- | -------------------------------------- |
| T3 Code    | `f6f7d87a-4dff-45c5-86c8-35e635f93e00` |
| AgentsView | `de512f07-2eb4-411b-953b-8eb5f2a50eb1` |
| Argo CD    | `783692ad-db5b-4fb7-a869-5ff7da1386b2` |
| Radar      | `8eeae712-bf0f-4d3c-ac34-fb8388865590` |
| OpenClaw   | `afbc2b4d-2887-4a2d-a534-1d57bf6504bc` |
| Rex        | `da7d0f62-2984-487c-8ad6-6e8c5f92bfa7` |

Use the app logos to identify entries in the sidebar. The browser tab keeps the Workspace title
and favicon while you switch apps.

Press `F` with focus on Workspace, or choose **Toggle Fullscreen** from its command palette, to
hide navigation and fill the browser window with the selected app. Use the exit button to return
to the switcher. The embedded frame also permits an app's own fullscreen control.

The Rex logo opens the [Rex connection guide](REX-SETUP.md#enroll-and-connect) in a new tab.
Use the native Rex client on your tailnet to connect to the server.

## Pair T3 Code

Complete Google SSO and open the T3 Code entry. In its pairing form, paste a fresh token from:

```bash
kubectl exec -n t3code deployment/t3code -c app -- t3 auth pairing create --label workspace
```

Treat the token like a password. A session created on the direct T3 Code hostname uses a different
browser origin, so pair once on Workspace as well.

AgentsView still prompts for its existing bearer token on the first visit through Workspace.
See [AgentsView credentials](AGENTSVIEW-SETUP.md#credentials-and-first-deployment).

## Sign in to Argo CD and OpenClaw

Use Argo CD's existing username and password in its Workspace entry. Its Google callback is configured for
the direct Argo CD hostname, which remains available for Argo CD's Google sign-in.

In the OpenClaw entry, enter the existing gateway token and approve the browser if prompted. Apply
the same [device approval steps](OPENCLAW-SETUP.md#provider-setup-and-browser-pairing) used for direct
OpenClaw access.

## Add a service

Add a UUIDv4 as the `name` and a ClusterIP Service URL in
[config.yaml](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/workspace/config.yaml). Use `open_mode: iframe` and
`proxy: true` so Muximux embeds the service through the Workspace hostname. Update Workspace's
egress policy and the target workload's ingress policy for the service port. The entire portal is
available to the `Admins` group, so only add apps appropriate for that group.

For a logo, add the image to [the icons directory](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/workspace/icons/README.md)
and map it to `<uuid>.png` in the `workspace-icons` ConfigMap generator. Set `icon.type: custom`
and `icon.file: <uuid>.png` on the app entry.

Edit the config in Git. After Argo CD syncs a change, verify the aliases, T3 Code and OpenClaw
WebSocket connections, and fullscreen. An unauthenticated visit should redirect to Google, and
a signed-in account outside the admin group should receive HTTP 403.
