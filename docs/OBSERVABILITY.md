# Observability

The observability stack runs in `observability` (ArgoCD sync wave `4`) alongside **Radar** in
`radar`.

## Components

| Component                                         | Manifest Directory                                              | Storage / Retention              | Purpose                                                               |
| ------------------------------------------------- | --------------------------------------------------------------- | -------------------------------- | --------------------------------------------------------------------- |
| **VMSingle** (`victoria-metrics-k8s-stack`)       | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | `50Gi` `longhorn-backup` / `90d` | Single-node metrics store (Prometheus-compatible HTTP API on `:8428`) |
| **VMAgent** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless (1 replica)            | Scrapes cluster, node, etcd (`:2381`), and app targets every `30s`    |
| **VMAlert** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless                        | Evaluates metrics `VMRule`s + converted `PrometheusRule`s             |
| **vmalert-logs** (`victoria-metrics-k8s-stack`)   | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Stateless                        | Evaluates `type: vlogs` LogsQL `VMRule`s against `VLSingle`           |
| **VMAlertmanager** (`victoria-metrics-k8s-stack`) | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Ephemeral (1 replica)            | Routes alerts to Slack (`#alerts`)                                    |
| **Grafana** (`victoria-metrics-k8s-stack`)        | `kubernetes/workloads/observability/victoria-metrics-k8s-stack` | Sidecar dashboards               | Dashboards and Explore UI for VictoriaMetrics + VictoriaLogs          |
| **VLSingle** (`victoria-logs-single`)             | `kubernetes/workloads/observability/victoria-logs`              | `20Gi` `longhorn-backup` / `30d` | Single-node log store (LogsQL HTTP API on `:9428`)                    |
| **vlagent** (`victoria-logs-collector` DaemonSet) | `kubernetes/workloads/observability/victoria-logs-collector`    | `/var/lib/vlagent` (`1GB` cap)   | Ships pod logs from every node to `VLSingle` with bounded disk buffer |
| **prometheus-operator-crds**                      | `kubernetes/workloads/observability/prometheus-operator-crds`   | Cluster CRDs                     | Owns `monitoring.coreos.com/v1` CRDs                                  |
| **metrics-server**                                | `kubernetes/workloads/kube-system/metrics-server`               | Stateless                        | Powers `kubectl top` and HPA metrics                                  |
| **Radar**                                         | `kubernetes/workloads/apps/radar`                               | `1Gi` `longhorn` (SQLite)        | Live topology, Hubble traffic, timeline, and MCP server               |

## Accessing Dashboards

- **Grafana**: `https://grafana.${SECRET_DOMAIN}` (protected by Authentik `user-access` — admins
  and users). Admin credentials come from the `grafana-admin-creds` 1Password item (`username`,
  `password`).
- **Radar**: `https://radar.${SECRET_DOMAIN}` or via [Workspace](WORKSPACE-SETUP.md) (see
  [Radar Setup](RADAR-SETUP.md)).

Local port-forwards for debugging:

```sh
kubectl port-forward -n observability svc/victoria-metrics-k8s-stack-grafana 3000:80
kubectl port-forward -n observability svc/vmsingle-victoria-metrics-k8s-stack 8428:8428
kubectl port-forward -n observability svc/victoria-logs-single-server 9428:9428
kubectl port-forward -n observability svc/vmalertmanager-victoria-metrics-k8s-stack 9093:9093
```

## Metrics Scraping

`VMAgent` sets `selectAllByDefault: true`, and the VictoriaMetrics Operator enables Prometheus
conversion (`disable_prometheus_converter: false`), so any `ServiceMonitor`, `PodMonitor`, or
`PrometheusRule` in any namespace is discovered automatically.

- `prometheus-node-exporter` (`allowPrivilegeEscalation: false`) and `kube-state-metrics` are enabled.
- Default `kubeProxy` and `kubeEtcd` scrapes are disabled; an `inlineScrapeConfig` scrapes Talos
  `etcd` directly on `192.168.1.{55,179,154}:2381`.
- `VMAgent` sets `promscrape.streamParse=true` and `promscrape.maxScrapeSize=64MiB`.

## Alerting (Slack)

`VMAlert` evaluates metrics `VMRule`s (excluding `vmalert: logs`); `vmalert-logs` evaluates
`type: vlogs` LogsQL `VMRule`s (`vmalert: logs`) against `VLSingle`. The default
`RecordingRulesNoData` rule is disabled.

Custom `VMRule` suites under `kubernetes/workloads/observability/victoria-metrics-k8s-stack/`:

- `vmrule-etcd.yaml`: no leader, fewer than 3 members, leader flapping, DB size > 8 GiB.
- `vmrule-longhorn.yaml`: node/disk not ready, disk unschedulable, pressure (> 85% / > 95%), node count < 3.
- `vmrule-storage.yaml`: 30-day PVC fill prediction, `/var` usage > 85%, Longhorn degraded/faulted, node temperatures (> 75°C / > 85°C).
- `vmrule-logs.yaml`: repeated `cert-manager` errors and `OOMKilled` log entries.

`VMAlertmanager` posts firing and resolved alerts to Slack `#alerts` using the
`alertmanager-slack-webhook` 1Password item:

- Grouping disabled (`group_by: ["..."]`, `group_wait: 0s`, `group_interval: 15s`) for live delivery.
- `repeat_interval`: `1h` (`critical`), `4h` (default), `24h` (`info`); `severity = "none"` routed to `"null"`.
- Inhibition rules suppress `warning`/`info` when `critical` fires (and `info` when `warning` fires)
  for matching `alertname` and `namespace`.

## Log Aggregation (VictoriaLogs + `vlagent`)

`victoria-logs-collector` (`vlagent`) runs as a DaemonSet on all nodes (with control-plane
tolerations), reading `/var/log` read-only and buffering under `/var/lib/vlagent` with
`-remoteWrite.maxDiskUsagePerURL=1GB`.

Logs ship to `http://victoria-logs-single-server.observability.svc.cluster.local:9428` (`30d`
retention on `20Gi` `longhorn-backup`) and are queried in Grafana's `VictoriaLogs` datasource via
`kubernetes.pod_namespace`, `kubernetes.pod_name`, and `kubernetes.container_name`.

## Dashboards

Grafana's sidecar watches all namespaces (`searchNamespace: ALL`) for ConfigMaps labeled
`grafana_dashboard: "1"`. Bundled custom dashboards cover **Longhorn** (`dashboard-longhorn.yaml`)
and **Node Temperatures** (`dashboard-node-temperatures.yaml`).
