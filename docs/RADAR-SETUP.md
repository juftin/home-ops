# Radar Setup

[Radar](https://github.com/skyhook-io/radar) is a Kubernetes topology, Hubble traffic, resource,
and timeline explorer served at `https://radar.${SECRET_DOMAIN}` and via
[Workspace](WORKSPACE-SETUP.md) behind Authentik admin Google SSO.

## Access

| Layer      | Configuration                                                                                                                      |
| ---------- | ---------------------------------------------------------------------------------------------------------------------------------- |
| Route      | `HTTPRoute/authentik-protected` (`radar.${SECRET_DOMAIN}`) -> Authentik embedded proxy (`admin-access` policy in `blueprint.yaml`) |
| Workspace  | Embedded at `/proxy/8eeae712-bf0f-4d3c-ac34-fb8388865590/`                                                                         |
| Network    | `CiliumNetworkPolicy` permits TCP `9280` only from `authentik` server pods and `workspace`                                         |
| App origin | `allowedHosts` and `trustedOrigins` allow only `radar.${SECRET_DOMAIN}` and `workspace.${SECRET_DOMAIN}`                           |

Envoy Gateway's `BackendTrafficPolicy` sets `requestTimeout: 0s` so Server-Sent Events streams stay
open.

## Security & RBAC

Radar uses scoped operational RBAC rather than `cluster-admin`:

- **Allowed**: cluster-wide read (`get`/`list`/`watch`) across core resources, workloads, RBAC
  views, webhooks, admission policies, pod logs, and common CRDs; operational writes for pod
  delete/eviction/exec/ephemeral debug/port-forward, workload restart/scale/edit/rollback,
  ConfigMap/Service/PVC/Ingress edits, Job/CronJob triggers, HPA edits, and Argo CD `Application`
  sync/refresh.
- **Excluded**: no cluster-wide Secret reads or writes (`rbac.secrets: false`; only `get` on
  `hubble-relay-client-certs` for Hubble mTLS), no `impersonate` (`auth.mode: none`), no
  RBAC/Node/Namespace/CRD/Webhook writes, no Helm writes, no self-upgrade, and telemetry off.

## Data Sources

- **Hubble**: Connects to `hubble-relay.kube-system:443` with CronJob-managed mTLS certs
  (`hubble-relay-client-certs`).
- **Metrics**: Pod/node metrics from `metrics-server`; charts and rightsizing from
  `vmsingle-victoria-metrics-k8s-stack.observability.svc.cluster.local:8428`
  (`prometheusSingleCluster: true`).
- **Timeline**: SQLite persisted on a `1Gi` `longhorn` PVC (`Recreate`, 7-day retention).
- **Argo CD deep diff**: Uses read-only local account `radar` (`accounts.radar: apiKey`,
  `applications, get, */*` in bootstrap values) via `ExternalSecret/radar-argocd` mounted at
  `/etc/radar/argocd/token` (`optional: true`, Reloader enabled).

## Provision the Argo CD Deep-Diff Token

After merging changes to bootstrap values:

```sh
task argocd:bootstrap
task argocd:bootstrap:verify

kubectl -n argocd port-forward svc/argocd-server 8080:80 &
ARGOCD_PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)
argocd login localhost:8080 --plaintext --username admin --password "$ARGOCD_PASS"
argocd account generate-token --account radar
```

Save the token in the **homelab** 1Password item `radar` as password field `ARGOCD_TOKEN`, sync,
and restart once (Reloader ignores initial Secret creation, then handles rotations automatically):

```sh
kubectl annotate externalsecret -n radar radar-argocd force-sync="$(date +%s)" --overwrite
kubectl wait -n radar --for=condition=Ready externalsecret/radar-argocd --timeout=120s
kubectl rollout restart deploy/radar -n radar
```

## MCP Server

`mcp.enabled: true` serves Radar's read/write MCP endpoint at `/mcp`. Because the public URL sits
behind Authentik Google SSO, connect locally over port-forward:

```sh
kubectl port-forward -n radar svc/radar 9280:9280
```

Point your MCP client at `http://localhost:9280/mcp` (Streamable HTTP). Use read-only tools for
diagnostics — make persistent changes in Git so Argo CD remains the source of truth.

## Verify

```sh
kubectl get pods,svc,pvc -n radar
kubectl auth can-i list secrets -A --as=system:serviceaccount:radar:radar                                        # expect: no
kubectl auth can-i impersonate users --as=system:serviceaccount:radar:radar                                      # expect: no
kubectl auth can-i patch clusterroles --as=system:serviceaccount:radar:radar                                     # expect: no
kubectl auth can-i patch nodes --as=system:serviceaccount:radar:radar                                            # expect: no
kubectl auth can-i get secrets/hubble-relay-client-certs -n kube-system --as=system:serviceaccount:radar:radar   # expect: yes
kubectl auth can-i create pods --subresource=exec -n echo --as=system:serviceaccount:radar:radar                 # expect: yes
```
