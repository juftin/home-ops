# Radar Setup

[Radar](https://github.com/skyhook-io/radar) is a Kubernetes topology, resource, and event
explorer. It runs read-only in namespace `radar` and is served at
`https://radar.${SECRET_DOMAIN}` behind Pomerium Google SSO for the `Admins` group.

The workload lives in `kubernetes/workloads/apps/radar/` and uses the upstream
[`radar` Helm chart](https://github.com/skyhook-io/helm-charts) pinned in `kustomization.yaml`.
Renovate bumps the chart; the image tag follows the chart's `appVersion`.

## Access

| Layer      | Configuration                                                                                                    |
| ---------- | ---------------------------------------------------------------------------------------------------------------- |
| Edge       | Explicit Cloudflare Tunnel rule to `pomerium-proxy` (before the wildcard rule)                                   |
| SSO        | `Ingress` `radar` in `kubernetes/workloads/network/pomerium/ingresses.yaml`, labeled `pomerium.io/group: admins` |
| Network    | `CiliumNetworkPolicy` allows port 9280 only from the `pomerium-proxy` pods                                       |
| App's auth | `auth.mode: none`; Pomerium is the only way in, and Radar accepts only its own hostnames via `allowedHosts`      |

The Ingress sets `idle_timeout: 0s` so Radar's Server-Sent Events streams are not cut at
Pomerium's default route timeout.

## Read-only guarantees

- The ServiceAccount's ClusterRole grants `get`/`list`/`watch` only, plus `create` on
  `selfsubjectaccessreviews` for capability detection.
- `rbac.secretAccess: none` and `rbac.traffic: false`: Radar reads no Secrets, including the Hubble
  and Whisker client certificates used for traffic views.
- `disableExec`, `disableHelmWrite`, and `disableSelfUpgrade` are on; `rbac.podExec`,
  `rbac.portForward`, `rbac.helm`, and `rbac.selfUpgrade` are off.
- The MCP endpoint and anonymous usage reporting are disabled.
- Pod logs remain readable (`rbac.podLogs` default) — anything admins can see in logs is visible
  in Radar.

## Data sources

- **Metrics**: pod/node CPU and memory come from metrics-server (`rbac.metrics`, default on).
- **Prometheus**: `traffic.prometheusUrl` points at `kube-prometheus-stack-prometheus` in
  `observability` for workload metrics and rightsizing. `prometheusSingleCluster` asserts the
  backend serves only this cluster. Radar shows whatever Prometheus returns, regardless of its RBAC.
- **Timeline**: events persist in SQLite on a 1Gi `node-local` PVC (7-day retention, 800Mi cap),
  so history survives restarts. The pod is pinned to that volume's node and uses `Recreate`.
- **Not enabled**: Hubble traffic views (Hubble is disabled in Cilium), cost views (no OpenCost),
  and the Argo CD deep-diff integration (needs an Argo CD API token; Argo CD `Application`s are
  already visible as resources).

## Verify

```bash
kubectl get pods,svc -n radar
kubectl auth can-i --list --as=system:serviceaccount:radar:radar | grep -v "get list watch"
kubectl auth can-i get secrets -A --as=system:serviceaccount:radar:radar   # expect: no
kubectl auth can-i create pods/exec -n default --as=system:serviceaccount:radar:radar   # expect: no
```

Then open `https://radar.${SECRET_DOMAIN}`, complete Google SSO as an admin, and confirm the
topology and resource views load.
