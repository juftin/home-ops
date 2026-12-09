# Observability

The observability stack runs in the `observability` namespace (ArgoCD sync wave `4`) alongside **Radar** in the `radar` namespace.

## Components

| Component                                    | Manifest Directory                                         | Storage / Retention        | Purpose                                                 |
| -------------------------------------------- | ---------------------------------------------------------- | -------------------------- | ------------------------------------------------------- |
| **Prometheus** (`kube-prometheus-stack`)     | `kubernetes/workloads/observability/kube-prometheus-stack` | `30Gi` `node-local` / `30d` | Scrapes cluster, node, and app metrics every `30s`      |
| **Alertmanager** (`kube-prometheus-stack`)   | `kubernetes/workloads/observability/kube-prometheus-stack` | Ephemeral                  | Routes firing and resolved alerts to Slack (`#alerts`)  |
| **Grafana** (`kube-prometheus-stack`)        | `kubernetes/workloads/observability/kube-prometheus-stack` | Sidecar dashboards         | Dashboards and Explore UI for Prometheus + Loki         |
| **Loki** (`SingleBinary`, TSDB v13)          | `kubernetes/workloads/observability/loki`                  | `10Gi` `node-local` / `7d` | Aggregates and indexes pod logs (`168h` retention)      |
| **Grafana Alloy** (DaemonSet)                | `kubernetes/workloads/observability/alloy`                 | Stateless                  | Discovers pods on every node and pushes logs to Loki    |
| **metrics-server**                           | `kubernetes/workloads/kube-system/metrics-server`          | Stateless                  | Powers `kubectl top` and HPA metrics                    |
| **Radar**                                    | `kubernetes/workloads/apps/radar`                          | Ephemeral                  | Live topology, Hubble traffic, events, and MCP server   |

______________________________________________________________________

## Accessing Dashboards

- **Grafana**: `https://grafana.${SECRET_DOMAIN}` (protected by Pomerium `Admins` Google SSO). Admin credentials are synced from the `grafana-admin-creds` 1Password item (`username`, `password`) via `ExternalSecret/grafana-admin-creds`.
- **Radar**: `https://radar.${SECRET_DOMAIN}` or via [Workspace](WORKSPACE-SETUP.md) (see [RADAR-SETUP.md](RADAR-SETUP.md)).

For local port-forwarding when debugging without ingress:

```sh
kubectl port-forward -n observability svc/kube-prometheus-stack-grafana 3000:80
kubectl port-forward -n observability svc/kube-prometheus-stack-prometheus 9090:9090
kubectl port-forward -n observability svc/kube-prometheus-stack-alertmanager 9093:9093
```

______________________________________________________________________

## Metrics Scraping

Prometheus is configured with `serviceMonitorSelectorNilUsesHelmValues: false`, `podMonitorSelectorNilUsesHelmValues: false`, and `ruleSelectorNilUsesHelmValues: false`, so it automatically discovers any `ServiceMonitor`, `PodMonitor`, or `PrometheusRule` in **any** namespace without extra labels.

- `node-exporter` and `kube-state-metrics` are enabled by default.
- `kubeProxy` and `kubeEtcd` default rules/scrapes are disabled (Cilium replaces `kube-proxy`, and Talos etcd metrics are not exposed to Prometheus by default).

______________________________________________________________________

## Alerting (Slack)

Alertmanager routes all alerts (except `Watchdog`, which goes to `"null"`) to Slack channel `#alerts` with `send_resolved: true`:

- `group_wait: 30s`, `group_interval: 5m`, `repeat_interval: 4h`.
- Webhook URL is synced from the `alertmanager-slack-webhook` 1Password item (field `webhook-url`) via `ExternalSecret/alertmanager-slack-webhook`.

______________________________________________________________________

## Log Aggregation (Loki + Alloy)

Grafana Alloy runs as a DaemonSet (with control-plane tolerations) and labels pod logs with:

- `namespace`, `pod`, `container`, `node_name`, and `app` (from `app.kubernetes.io/name`).

Logs are pushed to `http://loki.observability.svc.cluster.local:3100/loki/api/v1/push` and queried in Grafana via the pre-configured `Loki` datasource (e.g. `{namespace="t3code", container="app"}`).

______________________________________________________________________

## Adding Dashboards

Grafana's dashboard sidecar watches all namespaces (`searchNamespace: ALL`) for ConfigMaps labeled `grafana_dashboard: "1"`. Add a ConfigMap with that label in any app's directory and Grafana will load it automatically.
