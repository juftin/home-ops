# Radar Setup

[Radar](https://github.com/skyhook-io/radar) is a Kubernetes topology, traffic, resource, and
event explorer. It runs in namespace `radar` and is served at `https://radar.${SECRET_DOMAIN}`
and through the [Workspace](WORKSPACE-SETUP.md) switcher behind Pomerium Google SSO for the
`Admins` group.

The workload lives in `kubernetes/workloads/apps/radar/` and uses the upstream
[`radar` Helm chart](https://github.com/skyhook-io/helm-charts) pinned in `kustomization.yaml`.
Renovate bumps the chart; the image tag follows the chart's `appVersion`.

## Access

| Layer      | Configuration                                                                                                                               |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| Edge       | Explicit Cloudflare Tunnel rule to `pomerium-proxy` (before the wildcard rule)                                                              |
| SSO        | `Ingress` `radar` in `kubernetes/workloads/network/pomerium/ingresses.yaml`, labeled `pomerium.io/group: admins`                            |
| Workspace  | Embedded in Muximux (`kubernetes/workloads/apps/workspace/config.yaml`) via `/proxy/8eeae712-bf0f-4d3c-ac34-fb8388865590/`                  |
| Network    | `CiliumNetworkPolicy` allows port 9280 only from `pomerium-proxy` and `workspace` (which itself only accepts ingress from `pomerium-proxy`) |
| App origin | `allowedHosts` and `trustedOrigins` allow only `radar.${SECRET_DOMAIN}` and `workspace.${SECRET_DOMAIN}`                                    |

The Ingress enables `allow_websockets: "true"` for pod terminals/port-forwarding and sets
`idle_timeout: "0s"` so Radar's Server-Sent Events streams are not cut at Pomerium's default
route timeout.

## Security & RBAC

Radar runs with scoped operational permissions rather than `cluster-admin`:

- **Read access**: cluster-wide `get`/`list`/`watch` across core resources, workloads, metrics,
  RBAC (`viewRBAC`), webhooks (`viewWebhooks`), admission policies (`viewAdmissionPolicies`),
  pod logs (`podLogs`), and common CRDs (Argo CD, Cilium, cert-manager, ExternalSecrets,
  Envoy Gateway, Prometheus, etc.).
- **Operational writes**:
  - Pods: delete, eviction, exec (`podExec`), debug ephemeral containers, port-forward (`portForward`).
  - Workloads & autoscaling: restart, scale, edit, rollback, and delete on Deployments,
    StatefulSets, DaemonSets, ReplicaSets, Jobs, CronJobs (plus Job creation for triggers),
    and HPAs.
  - Config & networking: edit/delete ConfigMaps, Services, PVCs, and Ingresses.
  - GitOps: patch/update Argo CD `Application`s (sync, refresh, hard refresh).
- **Explicitly excluded**:
  - **No cluster-wide Secret reads or writes**: `rbac.secrets` is `false`. The only Secret grant is
    `get` on `hubble-relay-client-certs` (and `whisker-backend-key-pair`) via `rbac.traffic: true`
    for Hubble Relay mTLS.
  - **No impersonation**: `auth.mode: none` avoids granting `impersonate` on `users`/`groups` to
    the Radar ServiceAccount; access is enforced at the network perimeter by Pomerium and Cilium.
  - **No RBAC, Node, Namespace, CRD, or Webhook writes**: Radar cannot escalate its own roles,
    modify cluster policies, or cordon/drain bare-metal Talos nodes.
  - **No Helm writes, self-upgrade, or telemetry**: Argo CD and Renovate own releases and
    upgrades (`disableHelmWrite`, `disableSelfUpgrade`, `usageReporting.enabled: false`).
- **Admin-only blast radius**: because pod exec and workload edits span cluster namespaces, treat
  Radar as admin-only (`pomerium.io/group: admins`).

## Data sources

- **Hubble (live traffic)**: Cilium runs Hubble with `hubble-relay` (`hubble.relay.enabled: true`)
  and CronJob-managed mTLS certificates (`hubble.tls.auto.method: cronJob`,
  `hubble.relay.tls.server.mtls: true`). Radar connects directly to `hubble-relay.kube-system:443`
  using `hubble-relay-client-certs` to power the Traffic view and policy-drop attribution.
  Hubble metrics (`dns`, `drop`, `tcp`, `flow`, `port-distribution`, `icmp`) are also scraped by
  Prometheus with Grafana dashboards enabled.
- **Metrics**: pod/node CPU and memory come from metrics-server (`rbac.metrics`, default on).
- **Metrics backend**: `traffic.prometheusUrl` points at `vmsingle-victoria-metrics-k8s-stack`
  (port `8428`) in `observability` for workload metrics and rightsizing. `prometheusSingleCluster`
  asserts the backend serves only this cluster. Radar shows whatever VictoriaMetrics returns,
  regardless of its RBAC.
- **Timeline**: events persist in SQLite on a 1Gi `node-local` PVC (7-day retention, 800Mi cap),
  so history survives restarts. The pod is pinned to that volume's node and uses `Recreate`.
- **Argo CD (deep diff)**: Radar connects to `http://argocd-server.argocd.svc.cluster.local:80`
  using a read-only local `radar` account (`accounts.radar: apiKey`, `applications, get, */*` in
  `bootstrap/helmfile.d/templates/values.yaml.gotmpl`). `ExternalSecret/radar-argocd` syncs the
  `ARGOCD_TOKEN` field from the `radar` 1Password item into `radar-argocd-secret`, mounted at
  `/etc/radar/argocd/token` (`RADAR_ARGOCD_TOKEN_FILE`). The volume is `optional: true`, so Radar
  starts cleanly before the token is provisioned, and `reloader.stakater.com/auto: "true"` restarts
  Radar automatically on subsequent Secret rotations (initial creation requires a one-time rollout
  restart because Reloader does not reload on create by default). Secret values in diffs are
  automatically redacted by Radar.
- **Not enabled**: cost views (no OpenCost).

## Provision the Argo CD deep-diff token

Argo CD's local `radar` account lives in bootstrap Helmfile values, so merging alone does not
apply it. After merging, run from the main checkout with local cluster credentials:

```bash
# 1. Apply the Argo CD bootstrap change (adds the read-only `radar` API account)
task argocd:bootstrap
task argocd:bootstrap:verify

# 2. Mint an API token for the `radar` account (port-forward or use argocd CLI login)
kubectl -n argocd port-forward svc/argocd-server 8080:80 &
ARGOCD_PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)
argocd login localhost:8080 --plaintext --username admin --password "$ARGOCD_PASS"
argocd account generate-token --account radar
```

Store the printed token in the **homelab** 1Password vault in an item named **`radar`** with a
password field named **`ARGOCD_TOKEN`**, then trigger a sync:

```bash
kubectl annotate externalsecret -n radar radar-argocd force-sync="$(date +%s)" --overwrite
kubectl wait -n radar --for=condition=Ready externalsecret/radar-argocd --timeout=120s
kubectl rollout restart deploy/radar -n radar
kubectl rollout status deploy/radar -n radar --timeout=120s
```

Stakater Reloader ignores initial Secret creation by default, so the one-time rollout restart loads
`/etc/radar/argocd/token` on first setup; future token rotations restart `Deployment/radar`
automatically. After restart, Settings → Argo CD shows the environment-managed connection as active.

## MCP & AI investigations

`mcp.enabled: true` exposes Radar's built-in MCP server at `/mcp` and enables AI investigations.
Because `https://radar.${SECRET_DOMAIN}` requires interactive Google SSO via Pomerium (and
`CiliumNetworkPolicy` restricts pod-to-pod ingress on port `9280` to `pomerium-proxy` and
`workspace`), connect local MCP clients over `kubectl port-forward`:

```bash
kubectl port-forward -n radar svc/radar 9280:9280
```

Then point your MCP client's HTTP transport at `http://localhost:9280/mcp` (for example,
`claude mcp add radar --transport http http://localhost:9280/mcp`).

## Verify

```bash
kubectl get pods,svc -n radar
kubectl get pods,svc,job,cronjob -n kube-system -l app.kubernetes.io/part-of=cilium | grep hubble
kubectl auth can-i list secrets -A --as=system:serviceaccount:radar:radar                                        # expect: no
kubectl auth can-i impersonate users --as=system:serviceaccount:radar:radar                                      # expect: no
kubectl auth can-i patch clusterroles --as=system:serviceaccount:radar:radar                                     # expect: no
kubectl auth can-i patch nodes --as=system:serviceaccount:radar:radar                                            # expect: no
kubectl auth can-i get secrets/hubble-relay-client-certs -n kube-system --as=system:serviceaccount:radar:radar   # expect: yes
kubectl auth can-i create pods --subresource=exec -n echo --as=system:serviceaccount:radar:radar                 # expect: yes
```

Then open `https://radar.${SECRET_DOMAIN}` (and the Radar entry in
`https://workspace.${SECRET_DOMAIN}`), complete Google SSO as an admin, and confirm the
Topology, Traffic (Hubble), Resources, and Timeline views load.
