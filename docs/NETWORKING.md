# Networking & DNS

Reference for cluster IP allocation, Cilium L2 LoadBalancer networking, Gateway API, DNS, TLS
certificates, and ingress paths. For per-app recipes, see [App Access](APP-ACCESS.md).

## LAN IP Allocation (`192.168.1.0/24`)

| IP Address      | Owner / Service                       | Configured In                                           |
| --------------- | ------------------------------------- | ------------------------------------------------------- |
| `192.168.1.1`   | LAN router / default gateway          | `talos/talconfig.yaml`                                  |
| `192.168.1.55`  | `hp-elitedesk-800-g6-1` (Talos node)  | `talos/talconfig.yaml`                                  |
| `192.168.1.154` | `hp-elitedesk-800-g6-3` (Talos node)  | `talos/talconfig.yaml`                                  |
| `192.168.1.179` | `hp-elitedesk-800-g6-2` (Talos node)  | `talos/talconfig.yaml`                                  |
| `192.168.1.145` | Kubernetes API VIP (Talos L2 VIP)     | `talos/talconfig.yaml`                                  |
| `192.168.1.146` | `k8s-gateway` (LAN DNS, 2 replicas)   | `kubernetes/workloads/network/k8s-gateway/values.yaml`  |
| `192.168.1.147` | `envoy-internal` Gateway (2 replicas) | `kubernetes/workloads/network/envoy-gateway/envoy.yaml` |
| `192.168.1.148` | `envoy-external` Gateway (2 replicas) | `kubernetes/workloads/network/envoy-gateway/envoy.yaml` |

- **Pod CIDR**: `10.42.0.0/16`
- **Service CIDR**: `10.43.0.0/16`

## Layer-2 LoadBalancer (Cilium)

Cilium replaces `kube-proxy` and assigns LoadBalancer IPs from `CiliumLoadBalancerIPPool`
(`192.168.1.0/24`) via `CiliumL2AnnouncementPolicy`
([`networks.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/kube-system/cilium/networks.yaml)),
pinned to `spec.interfaces: ["^enp3s0$"]`. Services request static IPs using the
`lbipam.cilium.io/ips` annotation. Update `spec.interfaces` if adding a node with a different
primary NIC name.

## Traffic Paths

```mermaid
graph LR
    Internet["Internet Client"] --> CF["Cloudflare DNS + Tunnel"]
    CF -->|Public & protected apps| EnvoyExt["envoy-external<br/>192.168.1.148"]
    EnvoyExt -->|Public HTTPRoutes| Apps["Cluster Services"]
    EnvoyExt -->|HTTPRoute/authentik-protected| Auth["Authentik Embedded Proxy<br/>Google SSO (admin/user)"]
    Auth --> Apps
    LAN["LAN Client"] -->|DNS: k8s-gateway 192.168.1.146| EnvoyInt["envoy-internal<br/>192.168.1.147"]
    EnvoyInt --> Apps
    Tailnet["Tailscale Client"] -->|MagicDNS HTTPS| TS["Tailscale ingress-proxies"]
    TS --> Apps
```

1. **Public apps (`envoy-external`)**: `cloudflare-tunnel` (2 replicas) forwards
   `*.${SECRET_DOMAIN}`, `camply.rocks`, and `ntfy.camply.rocks` to `envoy-external`.
   `cloudflare-dns` (ExternalDNS) watches Gateways labeled `home-ops.io/cloudflare-dns=true` and
   `DNSEndpoint` resources to sync Cloudflare DNS records.
2. **Protected apps (Authentik)**: `HTTPRoute/authentik-protected` matches the 9 protected
   hostnames on `envoy-external` and forwards to `authentik-server:80` (embedded proxy outpost),
   which enforces Google SSO and `admin-access`/`user-access` policies before proxying upstream.
   See [Authentication](AUTHENTICATION.md) and [App Access](APP-ACCESS.md#google-sso-authentik).
3. **Internal LAN apps (`envoy-internal`)**: `k8s-gateway` (`192.168.1.146:53`) watches `HTTPRoute`
   and `Service` objects for `${SECRET_DOMAIN}` and returns `192.168.1.147`. Point your LAN router
   or DNS forwarder for `${SECRET_DOMAIN}` at `192.168.1.146`.
4. **Private tailnet apps (`tailscale`)**: The Tailscale operator serves annotated `Ingress`
   resources on the shared `ingress-proxies` ProxyGroup at `https://<app>.<tailnet-DNS-suffix>`.
   See [Tailscale Setup](TAILSCALE-SETUP.md).

## TLS Certificates (`cert-manager`)

`cert-manager` issues Let's Encrypt production certificates via Cloudflare DNS-01
(`ClusterIssuer/letsencrypt-production`, `160h` duration):

- Managed zones: `${SECRET_DOMAIN}` and `camply.rocks`.
- `${SECRET_DOMAIN/./-}-production-tls` covers `${SECRET_DOMAIN}` and `*.${SECRET_DOMAIN}` on both
  `envoy-external` and `envoy-internal`.
- `camply-rocks-production-tls` covers `camply.rocks` and `ntfy.camply.rocks` on `envoy-external`.
- Port `80` on both Gateways redirects `301` to HTTPS via `HTTPRoute/https-redirect`.

## Verification

```sh
kubectl get clusterissuer,certificate,certificaterequest -A
kubectl get gateway,httproute -A
kubectl get httproute -n authentik
```
