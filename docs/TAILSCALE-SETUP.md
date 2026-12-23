# Tailscale Setup

Tailscale provides private tailnet HTTPS endpoints (`https://<app>.<tailnet-DNS-suffix>`) without
Authentik OAuth redirects for `t3code`, `lunchmoney`, `homeassistant`, `ntfy`, and the `agentsview`
PostgreSQL collector Service (`agentsview-db`). (`rex` runs its own embedded Tailscale node.)
Funnel and Kubernetes API proxying are disabled.

The Kubernetes operator runs in `tailscale`. All HTTP `Ingress` resources share the two-replica
`ingress-proxies` userspace `ProxyGroup` (one proxy per node, with required anti-affinity and a
PDB), so adding new HTTPS Ingresses does not spawn extra proxy pods. See the official
[operator installation](https://tailscale.com/docs/kubernetes-operator/install-operator) and
[Ingress docs](https://tailscale.com/docs/kubernetes-operator/ingress).

## Tailnet Configuration

1. Enable **MagicDNS** and **HTTPS certificates** in the Tailscale admin console. Record the DNS
   suffix (e.g., `tail123abc.ts.net`) without scheme, hostname, or trailing dot.

2. Merge these entries into your tailnet policy for a trusted personal tailnet:

   ```json
   {
     "tagOwners": {
       "tag:k8s-operator": [
         "autogroup:admin"
       ],
       "tag:k8s": [
         "tag:k8s-operator"
       ]
     },
     "autoApprovers": {
       "services": {
         "tag:k8s": [
           "tag:k8s"
         ]
       }
     },
     "grants": [
       {
         "src": [
           "*"
         ],
         "dst": [
           "*"
         ],
         "ip": [
           "*"
         ]
       }
     ]
   }
   ```

   `autoApprovers.services` allows operator proxies to advertise Tailscale Services automatically.
   Shared Ingresses set `tailscale.com/http-redirect: "true"` so proxies can advertise the Service
   on port 80 while the HTTPS certificate is issued (port 80 only redirects to HTTPS). Confirm port
   443 responds before relying on a new hostname.

3. Under **Trust credentials**, create an OAuth client tagged `tag:k8s-operator` with write access
   to **General / Services**, **Devices / Core**, and **Keys / Auth Keys**.

## 1Password

Create an **API Credential** item named `tailscale` in the **homelab** vault:

| Field                  | Value                         | Kubernetes destination                                       |
| ---------------------- | ----------------------------- | ------------------------------------------------------------ |
| `client_id`            | Tailscale OAuth client ID     | `tailscale/operator-oauth:client_id`                         |
| `client_secret`        | Tailscale OAuth client secret | `tailscale/operator-oauth:client_secret`                     |
| `TAILSCALE_DNS_SUFFIX` | Tailnet DNS suffix            | `<consumer-namespace>/tailscale-config:TAILSCALE_DNS_SUFFIX` |

`ClusterExternalSecret/tailscale-config` distributes only `TAILSCALE_DNS_SUFFIX` to consumer
namespaces (currently `lunchmoney` and `t3code`); OAuth credentials stay in `tailscale`. Add a
namespace name to `namespaceSelectors` in
[`clusterexternalsecret.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/tailscale/tailscale/clusterexternalsecret.yaml)
to share the suffix with another app.

## Verify

```sh
kubectl get externalsecret -n tailscale tailscale
kubectl get clusterexternalsecret tailscale-config
kubectl get externalsecret -n t3code tailscale-config
kubectl get externalsecret -n lunchmoney tailscale-config
kubectl rollout status deployment/operator -n tailscale
kubectl get ingress -A --field-selector spec.ingressClassName=tailscale
```

Confirm each Ingress `ADDRESS` shows `<app>.<tailnet-DNS-suffix>`, proxies appear in the
Tailscale admin console tagged `tag:k8s`, HTTPS works from a tailnet client, and devices off the
tailnet cannot reach the private endpoints.
