# App Access

Choose the access pattern matching the workload's audience:

| Pattern                | Entry point                                  | Auth layer              | Config location                                           |
| ---------------------- | -------------------------------------------- | ----------------------- | --------------------------------------------------------- |
| Public                 | `envoy-external` + Cloudflare Tunnel         | App auth only           | `route:` in app `values.yaml`                             |
| Protected (Google SSO) | `envoy-external` -> Authentik embedded proxy | Google SSO + policy     | `kubernetes/workloads/auth/authentik/` (4-step checklist) |
| Internal LAN           | `envoy-internal` + `k8s-gateway`             | App auth / LAN only     | `route:` in app `values.yaml`                             |
| Private tailnet        | Tailscale `ingress-proxies`                  | Tailnet ACLs + app auth | `ingress:` in app `values.yaml`                           |

Reference examples:
[echo](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/echo/values.yaml)
(public),
[Lunch Money](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/lunchmoney/values.yaml)
(internal + Tailscale), and
[T3 Code](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/t3code/values.yaml)
(Authentik SSO + Tailscale).

## Public or Internal (Envoy Gateway)

For an app with one Service, add a chart-native `route:` block in `values.yaml`:

```yaml
route:
  app:
    hostnames: ['my-app.${SECRET_DOMAIN}']
    parentRefs:
      - name: envoy-external # or envoy-internal for LAN-only
        namespace: network
        sectionName: https
```

In `kustomization.yaml`, expose the Gateway API resource to offline Helm rendering:

```yaml
apiVersions:
  - gateway.networking.k8s.io/v1/HTTPRoute
```

- Public `*.${SECRET_DOMAIN}` hostnames need no Cloudflare Tunnel edit — the wildcard rule already
  forwards to `envoy-external`.
- Custom domains outside `*.${SECRET_DOMAIN}` also need a listener and `Certificate` in
  `kubernetes/workloads/network/envoy-gateway/` and an explicit rule in
  `kubernetes/workloads/network/cloudflare-tunnel/values.yaml`.
- For charts without native `route:` settings, commit a plain `HTTPRoute` manifest beside the app.

## Google SSO (Authentik)

Protected apps sit behind Authentik's embedded proxy outpost instead of per-app `HTTPRoute`s. No
`cloudflare-tunnel/values.yaml` edit is needed for `*.${SECRET_DOMAIN}` hostnames.

1. Add the hostname to
   [`protected-httproute.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/auth/authentik/protected-httproute.yaml).
2. Add a `ProxyProvider`, `Application`, `PolicyBinding` (`admin-access` or `user-access`), and
   embedded outpost provider reference in
   [`blueprint.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/auth/authentik/blueprint.yaml).
3. Add an egress rule allowing the app's Service port in
   [`authentik/networkpolicy.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/auth/authentik/networkpolicy.yaml)
   (`authentik-proxy-upstreams`).
4. If the app uses a `CiliumNetworkPolicy`, allow ingress from Authentik server pods:
   `k8s:io.kubernetes.pod.namespace: authentik`, `app.kubernetes.io/name: authentik`,
   `app.kubernetes.io/component: server`.

To change who can sign in, see [Managing Access](AUTHENTICATION.md#managing-access).

## Tailscale

Add an `ingress:` block in `values.yaml` to expose `https://my-app.<tailnet-DNS-suffix>` on the
shared `ingress-proxies` ProxyGroup:

```yaml
ingress:
  tailscale:
    suffix: tailscale
    className: tailscale
    annotations:
      tailscale.com/proxy-group: ingress-proxies
      tailscale.com/http-redirect: 'true'
    defaultBackend:
      service:
        name: my-app
        port:
          number: 8080
    tls:
      - hosts: [my-app]
```

If the app enforces a `CiliumNetworkPolicy`, allow its port from pods in `tailscale` labeled
`tailscale.com/parent-resource: ingress-proxies` and
`tailscale.com/parent-resource-type: proxygroup`. Tailscale bypasses Authentik SSO, so keep
application authentication enabled where needed. See [Tailscale Setup](TAILSCALE-SETUP.md).

## Special Cases & Verification

`argocd-webhook` (`POST webhooks.${SECRET_DOMAIN}/argocd/api/webhook`) is defined in
[`bootstrap/helmfile.d/templates/values.yaml.gotmpl`](https://github.com/juftin/home-ops/blob/main/bootstrap/helmfile.d/templates/values.yaml.gotmpl);
apply changes with `task argocd:bootstrap`.

Validate and test route changes using the
[branch testing workflow](TASKS.md#branch-testing-workflow), then run
[post-merge verification](TASKS.md#post-merge-verification).
