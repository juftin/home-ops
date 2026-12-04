# Workspace

Open `https://workspace.<domain>` and sign in with an account in the Pomerium `Admins` group.
Choose `S7Q4` for T3 Code or `K2M8` for AgentsView. Workspace uses the alias in the outer fragment
and iframe proxy prefix, for example `/#s7q4` and `/proxy/s7q4/`.

Press `F` with focus on Workspace, or choose **Toggle Fullscreen** from its command palette, to
hide navigation and fill the browser window with the selected app. Use the exit button to return
to the switcher. The embedded frame also permits an app's own fullscreen control.

## Pair T3 Code

Complete Google SSO and open `S7Q4`. In the T3 Code pairing form, paste a fresh token from:

```bash
kubectl exec -n t3code deployment/t3code -c app -- t3 auth pairing create --label workspace
```

Treat the token like a password. A session created on the direct T3 Code hostname uses a different
browser origin, so pair once on Workspace as well.

AgentsView still prompts for its existing bearer token on the first visit through Workspace.
See [AgentsView credentials](AGENTSVIEW-SETUP.md#credentials-and-first-deployment).

## Add a service

Add an opaque, unique `name`, a generic icon, and a ClusterIP Service URL in
[config.yaml](../kubernetes/workloads/apps/workspace/config.yaml). Use `open_mode: iframe` and
`proxy: true` so Muximux embeds the service through the Workspace hostname. Update Workspace's
egress policy and the target workload's ingress policy for the service port. The entire portal is
available to the `Admins` group, so only add apps appropriate for that group.

Edit the config in Git. After ArgoCD syncs a change, verify both aliases, a paired T3 Code session
with live updates, and fullscreen. An unauthenticated visit should redirect to Google, and a
signed-in account outside the admin group should receive HTTP 403.
