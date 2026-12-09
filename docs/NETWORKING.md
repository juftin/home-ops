# Networking & DNS

This document is the reference for cluster IP allocation, Cilium L2 networking, Gateway API, DNS, TLS certificates, and ingress paths. For per-app route examples, see [APP-ACCESS.md](APP-ACCESS.md).

## LAN IP Allocation (`192.168.1.0/24`)

| IP Address      | Owner / Service                       | Configured In                                                          |
| --------------- | ------------------------------------- | ---------------------------------------------------------------------- |
| `192.168.1.1`   | LAN router / default gateway          | `talos/talconfig.yaml`                                                 |
| `192.168.1.55`  | `hp-elitedesk-800-g6-1` (Talos node)  | `talos/talconfig.yaml`                                                 |
| `192.168.1.145` | Kubernetes API VIP (Talos L2 VIP)     | `talos/talconfig.yaml`                                                 |
| `192.168.1.146` | `k8s-gateway` (LAN DNS, port 53)      | `kubernetes/workloads/network/k8s-gateway/values.yaml`                 |
| `192.168.1.147` | `envoy-internal` Gateway (LAN HTTPS)  | `kubernetes/workloads/network/envoy-gateway/envoy.yaml`                |
| `192.168.1.148` | `envoy-external` Gateway (public)     | `kubernetes/workloads/network/envoy-gateway/envoy.yaml`                |

- **Pod CIDR**: `10.42.0.0/16`
- **Service CIDR**: `10.43.0.0/16`

______________________________________________________________________

## Layer-2 LoadBalancer (Cilium)

Cilium replaces `kube-proxy` and provides LoadBalancer IPs via `CiliumLoadBalancerIPPool` (`192.168.1.0/24`) and `CiliumL2AnnouncementPolicy` (`kubernetes/workloads/kube-system/cilium/networks.yaml`).

Services request static LAN IPs using the `lbipam.cilium.io/ips` annotation.

> [!NOTE]
> If you add a node with multiple active NICs, set `spec.interfaces` in `kubernetes/workloads/kube-system/cilium/networks.yaml` so L2 announcements stay on the primary LAN interface.

______________________________________________________________________

## Traffic Paths

```mermaid
graph LR
    Internet["Internet Client"] --> CF["Cloudflare DNS + Tunnel"]
    CF -->|Public apps| EnvoyExt["envoy-external<br/>192.168.1.148"]
    CF -->|OAuth-protected apps| Pom["pomerium-proxy<br/>Google SSO (Admins/Users)"]
    LAN["LAN Client"] -->|DNS: k8s-gateway 192.168.1.146| EnvoyInt["envoy-internal<br/>192.168.1.147"]
    Tailnet["Tailscale Client"] -->|MagicDNS HTTPS| TS["Tailscale Operator Proxies"]
    EnvoyExt --> Apps["Cluster Services"]
    Pom --> Apps
    EnvoyInt --> Apps
    TS --> Apps
```

1. **Public apps (`envoy-external`)**:
   - `cloudflare-tunnel` forwards `*.${SECRET_DOMAIN}` (and `camply.rocks` / `ntfy.camply.rocks`) to `envoy-external`.
   - `cloudflare-dns` (ExternalDNS) watches Gateways labeled `home-ops.io/cloudflare-dns=true` and `DNSEndpoint` resources to keep Cloudflare DNS records in sync.
2. **OAuth-protected apps (`pomerium`)**:
   - Explicit hostname rules in `kubernetes/workloads/network/cloudflare-tunnel/values.yaml` (placed **before** the wildcard rule) route to `https://pomerium-proxy.pomerium.svc.cluster.local:443`.
   - Pomerium `Ingress` objects in `kubernetes/workloads/network/pomerium/ingresses.yaml` enforce Google SSO and `Admins`/`Users` policies injected from `groups.sops.yaml`.
   - See [GOOGLE-OAUTH-SETUP.md](GOOGLE-OAUTH-SETUP.md) and [GATEWAY-ONBOARDING-CHECKLIST.md](GATEWAY-ONBOARDING-CHECKLIST.md).
3. **Internal LAN apps (`envoy-internal`)**:
   - `k8s-gateway` (`192.168.1.146:53`) watches `HTTPRoute` and `Service` objects for `${SECRET_DOMAIN}` and returns `192.168.1.147` for internal routes.
   - Configure your LAN router / DNS forwarder to forward queries for `${SECRET_DOMAIN}` to `192.168.1.146`.
4. **Private tailnet apps (`tailscale`)**:
   - The Tailscale Kubernetes operator creates userspace HTTPS proxies (`tag:k8s`) for annotated `Ingress` / `Service` resources at `https://<app>.<tailnet-DNS-suffix>`.
   - See [TAILSCALE-SETUP.md](TAILSCALE-SETUP.md).

______________________________________________________________________

## TLS Certificates (`cert-manager`)

`cert-manager` (`kubernetes/workloads/cert-manager/cert-manager/`) issues Let's Encrypt production certificates via DNS-01 using Cloudflare (`ClusterIssuer/letsencrypt-production`, `profile: shortlived`):

- Managed DNS zones: `${SECRET_DOMAIN}` and `camply.rocks`.
- Wildcard certificate `${SECRET_DOMAIN/./-}-production-tls` is requested in `network` (`kubernetes/workloads/network/envoy-gateway/certificate.yaml`) and mounted by both `envoy-external` and `envoy-internal` listeners.
- `camply-rocks-production-tls` covers `camply.rocks` and `ntfy.camply.rocks` and is mounted on `envoy-external`.
- HTTP (port 80) on both Gateways redirects permanently (`301`) to HTTPS via `HTTPRoute/https-redirect`.

### Verifying Certificates & Gateways

```sh
kubectl get clusterissuer,certificate,certificaterequest -A
kubectl get gateway,httproute -A
kubectl get ingress -n pomerium
```
