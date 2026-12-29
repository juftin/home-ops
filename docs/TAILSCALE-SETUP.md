# Tailscale Setup

Tailscale provides private tailnet HTTPS endpoints (e.g. `https://<app>.<tailnet-DNS-suffix>`) for
cluster services including `t3code`, `lunchmoney`, `ntfy`, and the `agentsview` PostgreSQL
collector database (while `rex` runs its own embedded Tailscale node). Install Tailscale on each
client device and join the same tailnet so browser, native, and CLI clients can connect directly
without a Pomerium OAuth redirect. Public hostnames retain Pomerium Google SSO where configured.

The Kubernetes operator runs in `tailscale` and manages HTTPS certificates and WebSocket proxying.
HTTP Ingresses use the shared `ingress-proxies` ProxyGroup. Its two userspace proxies run on separate
nodes, and a disruption budget keeps one available during voluntary evictions. Additional HTTPS
Ingresses can reference the same group without creating more proxy pods. Funnel and
Kubernetes API access are disabled. See the official
[operator installation](https://tailscale.com/docs/kubernetes-operator/install-operator) and
[Ingress documentation](https://tailscale.com/docs/kubernetes-operator/ingress).

## Tailnet Configuration

Enable MagicDNS and HTTPS certificates in the Tailscale admin console's DNS settings. Record
the DNS suffix displayed there, such as `tail123abc.ts.net`, without a scheme, hostname, or
trailing dot.

Merge these entries into the existing tailnet policy for a trusted personal tailnet. The grant
allows all tailnet devices to connect to one another and approved subnet routes on every port
and protocol, including future devices and services. Operator-managed proxies use the shared
`tag:k8s` by default, so new apps do not need their own tag definitions or grants.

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

The service auto-approver lets the tagged proxies advertise operator-managed Tailscale Services.
Each HTTPS Ingress has its own named Service on the tailnet. Tailnet grants can target an individual
Service (for example, `svc:t3code`) or a shared Service tag.

Shared ingresses use `tailscale.com/http-redirect: "true"` so the proxies can advertise a new
Service before its HTTPS certificate exists. Port 80 only redirects to HTTPS. Without the redirect,
the operator can wait for a certificate while the tailnet waits for an advertised Service host.
If the Service has ready hosts awaiting approval, approve them in the Tailscale admin console
or configure the service auto-approver above. An Ingress can show an address with only port 80
while certificate issuance is pending. Verify port 443 and an HTTPS response before cutting over.
See the [upstream certificate bootstrap issue](https://github.com/tailscale/tailscale/issues/20716).

Before migrating existing hostnames, verify a test Ingress on the group from a tailnet client.
The operator retires the standalone device and publishes the hostname as a Tailscale Service,
so allow for a brief interruption while DNS and HTTPS converge. Verify the production hostnames
and native clients after the cutover. For rollback, revert the Ingress annotations together with the
matching Cilium policy changes to restore standalone proxies.

Create an OAuth client under **Trust credentials** with the `tag:k8s-operator` tag and write
permissions for **General / Services**, **Devices / Core**, and **Keys / Auth Keys**. Store its
credentials in 1Password rather than Helm values or Git.

## Agent Sandbox ACLs

Isolated AI agent sandboxes (`kubernetes/workloads/apps/agents/`) use dedicated tags
(`tag:agent-gateway` and `tag:k8s-agent`) so inbound tailnet access can be restricted to admin
devices without granting agent tags outbound tailnet access. Add the tag definitions under
`tagOwners` and replace the wildcard grant with scoped grants (non-agent services keep existing
access; only `autogroup:admin` can reach sandbox tags on allowed ports):

```json
{
  "tagOwners": {
    "tag:k8s-operator": [
      "autogroup:admin"
    ],
    "tag:k8s": [
      "tag:k8s-operator"
    ],
    "tag:agent-gateway": [
      "tag:k8s-operator"
    ],
    "tag:k8s-agent": [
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
        "autogroup:admin"
      ],
      "dst": [
        "tag:agent-gateway"
      ],
      "ip": [
        "tcp:80",
        "tcp:443"
      ]
    },
    {
      "src": [
        "autogroup:admin"
      ],
      "dst": [
        "tag:k8s-agent"
      ],
      "ip": [
        "tcp:8080",
        "tcp:3000"
      ]
    },
    {
      "src": [
        "autogroup:member",
        "tag:k8s"
      ],
      "dst": [
        "autogroup:member",
        "tag:k8s"
      ],
      "ip": [
        "*"
      ]
    }
  ]
}
```

See [Agent Sandboxes Setup](AGENT-SANDBOX-SETUP.md) for deployment and verification steps.

## 1Password

Create an **API Credential** item named `tailscale` in the **homelab** vault with these fields:

| Field                  | Value                         | Kubernetes destination                                       |
| ---------------------- | ----------------------------- | ------------------------------------------------------------ |
| `client_id`            | Tailscale OAuth client ID     | `tailscale/operator-oauth:client_id`                         |
| `client_secret`        | Tailscale OAuth client secret | `tailscale/operator-oauth:client_secret`                     |
| `TAILSCALE_DNS_SUFFIX` | Tailnet DNS suffix            | `<consumer-namespace>/tailscale-config:TAILSCALE_DNS_SUFFIX` |

The Tailscale app owns the operator credentials
and a `ClusterExternalSecret` that distributes only `TAILSCALE_DNS_SUFFIX` to consumer namespaces
as `tailscale-config`. It currently selects `lunchmoney` and `t3code`; add namespace names to its selector to
share the configuration with other apps. OAuth credentials remain in the `tailscale` namespace.
See [ClusterExternalSecret](https://external-secrets.io/latest/api/clusterexternalsecret/).

Consumer apps import `tailscale-config` through `envFrom` or secret references so tailnet hostnames
are never stored in Git. Reloader restarts workloads when their referenced Secrets change.

Populate these fields before syncing the applications. Sync `home-ops-root` to register the
`tailscale` namespace and application, then sync `tailscale` before consumer apps. ArgoCD creates the
`tailscale` namespace automatically.
The operator waits for `operator-oauth` to exist before starting. A missing 1Password field
causes External Secrets reconciliation to fail; check its status if the endpoint does not appear.

## Connect and Verify

```bash
kubectl get externalsecret -n tailscale tailscale
kubectl get clusterexternalsecret tailscale-config
kubectl get externalsecret -n t3code tailscale-config
kubectl get externalsecret -n lunchmoney tailscale-config
kubectl rollout status deployment/operator -n tailscale
kubectl get ingress -n t3code t3code-tailscale
```

The Ingress `ADDRESS` should show `t3code.<tailnet-DNS-suffix>`. Confirm the proxy device appears
in the Tailscale admin console tagged `tag:k8s`. From a device with Tailscale on,
open `https://<Ingress-ADDRESS>` and enter the T3 Code bearer token.

Verify a provider session streams over WebSocket and the public hostname still requires Google
login. Devices without tailnet access should not reach the private endpoint.

For branch testing, run `task lint`, `task dev:validate`, and `task dev:start`; always finish with
`task dev:stop` after live checks.
