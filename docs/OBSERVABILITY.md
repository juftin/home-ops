# Observability

The observability stack runs in the `observability` namespace (ArgoCD sync wave `4`) alongside **Radar** in the `radar` namespace.

## Components

| Component                                         | Manifest Directory                                              | Storage / Retention              | Purpose                                                                |
| ------------------------------------------------- | --------------------------------------------------------------- | -------------------------------- | ---------------------------------------------------------------------- |
| **VMSingle** (`victoria-metrics-k8s-stack`)       | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | `50Gi` `longhorn-backup` / `90d` | Single-node metrics store (Prometheus-compatible HTTP API on `:8428`)  |
| **VMAgent** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless (1 replica)            | Scrapes all cluster, node, etcd (`:2381`), and app targets every `30s` |
| **VMAlert** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless                        | Evaluates metrics `VMRule`s + converted `PrometheusRule`s              |
| **vmalert-logs** (`victoria-metrics-k8s-stack`)   | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless                        | Evaluates `type: vlogs` LogsQL `VMRule`s against `VLSingle`            |
| **VMAlertmanager** (`victoria-metrics-k8s-stack`) | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Ephemeral (1 replica)            | Routes firing and resolved alerts to Slack (`#alerts`)                 |
| **Grafana** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Sidecar dashboards               | Dashboards and Explore UI for VictoriaMetrics + VictoriaLogs           |
| **VLSingle** (`victoria-logs-single`)             | `kubernetes/workloads/observability/victoria-logs`              | `20Gi` `longhorn-backup` / `30d` | Single-node log store (LogsQL HTTP API on `:9428`)                     |
| **vlagent** (`victoria-logs-collector` DaemonSet) | `kubernetes/workloads/observability/victoria-logs-collector`    | `/var/lib/vlagent` (`1GB` cap)   | Ships pod logs from every node to `VLSingle` with bounded disk buffer  |
| **prometheus-operator-crds**                      | `kubernetes/workloads/observability/prometheus-operator-crds`   | Cluster CRDs                     | Keeps `monitoring.coreos.com/v1` CRDs independent of KPS               |
| **metrics-server**                                | `kubernetes/workloads/kube-system/metrics-server`               | Stateless                        | Powers `kubectl top` and HPA metrics                                   |
| **Radar**                                         | `kubernetes/workloads/apps/radar`                               | Ephemeral                        | Live topology, Hubble traffic, events, and MCP server                  |

> **Migration note**: Legacy `kube-prometheus-stack`, `loki`, and `alloy` remain in `kubernetes/workloads/observability/` during the shadow soak (`specs/010-victoria-stack/`). They will be deleted in Phase 6 after live parity and backup-restore verification.

______________________________________________________________________

## Accessing Dashboards

- **Grafana**: `https://grafana.${SECRET_DOMAIN}` (protected by Pomerium `Admins` Google SSO). Admin credentials are synced from the `grafana-admin-creds` 1Password item (`username`, `password`) via `ExternalSecret/grafana-admin-creds`.
- **Radar**: `https://radar.${SECRET_DOMAIN}` or via [Workspace](WORKSPACE-SETUP.md) (see [RADAR-SETUP.md](RADAR-SETUP.md)).

For local port-forwarding when debugging without ingress:

```sh
kubectl port-forward -n observability svc/victoria-metrics-k8s-stack-grafana 3000:80
kubectl port-forward -n observability svc/vmsingle-victoria-metrics-k8s-stack 8428:8428
kubectl port-forward -n observability svc/victoria-logs-single-server 9428:9428
kubectl port-forward -n observability svc/vmalertmanager-victoria-metrics-k8s-stack 9093:9093
```

______________________________________________________________________

## Metrics Scraping

`VMAgent` (1 replica) is configured with `selectAllByDefault: true`, and the VictoriaMetrics Operator runs with `disable_prometheus_converter: false`. It automatically discovers and converts any `ServiceMonitor`, `PodMonitor`, or `PrometheusRule` in **any** namespace without extra labels. `prometheus-operator-crds` keeps `monitoring.coreos.com/v1` CRDs independent of `kube-prometheus-stack`.

- `prometheus-node-exporter` (with `allowPrivilegeEscalation: false`) and `kube-state-metrics` are enabled.
- `kubeProxy` and `kubeEtcd` default chart scrapes are disabled; `VMAgent` uses an explicit `inlineScrapeConfig` to scrape Talos `etcd` metrics on `192.168.1.{55,179,154}:2381`.
- `VMSingle` stores `90d` of metrics on a `50Gi` `longhorn-backup` PVC (backed up via Longhorn `RecurringBackup` to SeaweedFS).

______________________________________________________________________

## Alerting (Slack)

`VMAlert` evaluates metrics `VMRule`s (and converted `PrometheusRule`s) excluding label `vmalert: logs`. A dedicated `vmalert-logs` `VMAlert` evaluates `type: vlogs` LogsQL `VMRule`s (`vmalert: logs`) against `VLSingle` (`:9428`).

`VMAlertmanager` (1 replica) is wired to Slack channel `#alerts` (`send_resolved: true`) using the webhook URL synced from the `alertmanager-slack-webhook` 1Password item (mounted at `/etc/vm/secrets/alertmanager-slack-webhook/webhook-url` via `ExternalSecret/alertmanager-slack-webhook`):

- `group_wait: 30s`, `group_interval: 5m`, `repeat_interval: 4h`, with `Watchdog` routed to `"null"`.
- During the shadow soak (`specs/010-victoria-stack/`), the default route is temporarily set to `"null"` to avoid duplicate Slack notifications alongside legacy Alertmanager; switch it to `slack` at cutover.

______________________________________________________________________

## Log Aggregation (VictoriaLogs + `vlagent`)

`victoria-logs-collector` (`vlagent`) runs as a DaemonSet (with control-plane tolerations) reading `/var/log` read-only and checkpointing at `/var/lib/vlagent` with an explicit `-remoteWrite.maxDiskUsagePerURL=1GB` disk cap per node.

Logs are shipped to `http://victoria-logs-single-server.observability.svc.cluster.local:9428`, stored for `30d` on a `20Gi` `longhorn-backup` PVC, and queried in Grafana via the `VictoriaLogs` datasource (`victoriametrics-logs-datasource` plugin) using stream fields `kubernetes.pod_namespace`, `kubernetes.pod_name`, and `kubernetes.container_name`.

______________________________________________________________________

## Adding Dashboards

Grafana's dashboard sidecar watches all namespaces (`searchNamespace: ALL`) for ConfigMaps labeled `grafana_dashboard: "1"`. Add a ConfigMap with that label in any app's directory and Grafana will load it automatically.
