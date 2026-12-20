# Observability Interface Contracts

**Feature**: `010-victoria-stack`
**Date**: 2026-12-19

## Internal Service Endpoints (In-Cluster Only — No `vmauth`, No Public Exposure)

| Producer       | Service DNS (verify exact rendered name via `task dev:validate`)                   | Port   | Protocol / API                                                                                                    | Consumers                                                  |
| -------------- | ---------------------------------------------------------------------------------- | ------ | ----------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------- |
| `VMSingle`     | `http://vmsingle-victoria-metrics-k8s-stack.observability.svc.cluster.local`       | `8428` | Prometheus-compatible HTTP API (`/api/v1/query`, `/api/v1/query_range`, `/api/v1/write`, `/vmui`, `/tsdb-status`) | `VMAgent`, `VMAlert`, `Grafana`, `Radar`                   |
| `VLSingle`     | `http://victoria-logs-single-server.observability.svc.cluster.local`               | `9428` | VictoriaLogs HTTP API (`/insert/jsonline`, `/select/logsql/query`, `/select/vmui`)                                | `vlagent`, `Grafana`, `VMAlert`                            |
| `Grafana`      | `http://victoria-metrics-k8s-stack-grafana.observability.svc.cluster.local`        | `80`   | HTTP UI                                                                                                           | `Authentik` proxy (`blueprint.yaml`, `networkpolicy.yaml`) |
| `Alertmanager` | `http://vmalertmanager-victoria-metrics-k8s-stack.observability.svc.cluster.local` | `9093` | Alertmanager v2 API                                                                                               | `VMAlert`                                                  |

## External Integrations

- **Slack `#alerts`**: Alertmanager reads webhook URL from Kubernetes Secret `alertmanager-slack-webhook` (synced from 1Password via `ExternalSecret`).
- **Grafana Admin**: Grafana reads `username`/`password` from Kubernetes Secret `grafana-admin-creds` (synced from 1Password via `ExternalSecret`).
- **Authentik SSO**: Forward-auth / proxy blueprint references bundled Grafana Service on port `80` and matches its pod label `app.kubernetes.io/instance: victoria-metrics-k8s-stack`.
- **Radar**: `traffic.prometheusUrl` points at `VMSingle` port `8428` (`prometheusSingleCluster: true`).

## CRD & Label Contracts

- **`monitoring.coreos.com/v1`** (`ServiceMonitor`, `PodMonitor`, `PrometheusRule`): owned by `prometheus-operator-crds`; auto-converted by VM operator (`disable_prometheus_converter: false`).
- **Grafana Sidecar Dashboards**: ConfigMaps labeled `grafana_dashboard: "1"` in any namespace (`searchNamespace: ALL`).
- **Log Stream Fields** (`vlagent` default): `kubernetes.pod_namespace`, `kubernetes.pod_name`, `kubernetes.container_name`.
- **LogsQL Alert Evaluator (`vmalert-logs`)**: A dedicated `VMAlert` CR evaluates `VMRule` resources labeled `vmalert: logs` (`type: vlogs`) against `VLSingle:9428` and notifies `VMAlertmanager:9093`; the bundled metrics `VMAlert` excludes `vmalert: logs`.
