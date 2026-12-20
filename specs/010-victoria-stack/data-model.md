# Data Model: VictoriaStack Observability Resources

**Feature**: `010-victoria-stack`
**Date**: 2026-12-19

## Core Kubernetes & Victoria CRs

| Resource / Entity   | Kind / Chart                              | Key Attributes                                                                                                                  | Relationships / Consumers                                                                                     |
| ------------------- | ----------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| **Metrics Store**   | `VMSingle` (`victoria-metrics-k8s-stack`) | 1 replica, `retentionPeriod: 90d`, PVC `50Gi` (`longhorn-backup`), port `8428`                                                  | Receives writes from `VMAgent`; queried by `VMAlert`, `Grafana`, `Radar`                                      |
| **Metrics Scraper** | `VMAgent` (`victoria-metrics-k8s-stack`)  | 1 replica, `selectAllByDefault: true`, static `etcd` scrape (`192.168.1.{55,179,154}:2381`)                                     | Scrapes all converted `VMServiceScrape`/`VMPodScrape` and static targets; remote-writes to `VMSingle`         |
| **Log Store**       | `VLSingle` (`victoria-logs-single`)       | 1 replica, `retentionPeriod: 30d`, PVC `20Gi` (`longhorn-backup`), port `9428`                                                  | Receives writes from `vlagent`; queried by `Grafana` and `VMAlert` (LogsQL)                                   |
| **Log Collector**   | `DaemonSet` (`victoria-logs-collector`)   | Runs on all nodes (control-plane tolerations), mounts `/var/log` RO + `/var/lib/vlagent`, `-remoteWrite.maxDiskUsagePerURL=1GB` | Ships pod logs to `VLSingle`                                                                                  |
| **Alert Evaluator** | `VMAlert` (`victoria-metrics-k8s-stack`)  | Evaluates `VMRule`s (MetricsQL + LogsQL)                                                                                        | Queries `VMSingle` & `VLSingle`; pushes alerts to `Alertmanager`                                              |
| **Alert Router**    | `Alertmanager` (bundled)                  | 1 replica, ExternalSecret `alertmanager-slack-webhook`, `Watchdog` → `null`, `send_resolved: true`                              | Sends firing/resolved notifications to Slack `#alerts`                                                        |
| **Dashboard UI**    | `Grafana` (bundled)                       | ExternalSecret `grafana-admin-creds`, sidecar `grafana_dashboard: "1"` (`searchNamespace: ALL`)                                 | Default VM datasource + VictoriaLogs datasource plugin + Longhorn `22705` dashboard; fronted by Authentik SSO |
| **Monitoring CRDs** | `prometheus-operator-crds`                | Manages `monitoring.coreos.com/v1` (`ServiceMonitor`, `PodMonitor`, `PrometheusRule`, etc.)                                     | Consumed by 15+ workload Helm charts; converted automatically by VM operator                                  |

## Validation Rules

- Every PVC uses `storageClassName: longhorn-backup`.
- `vlagent` MUST set `-remoteWrite.maxDiskUsagePerURL=1GB` on every node.
- No plaintext secrets committed; `grafana-admin-creds` and `alertmanager-slack-webhook` come from 1Password via `ExternalSecret`.
- `VMRule`s cover: existing `etcd`, `longhorn`, and `camply` rules, plus PVC `predict_linear` (30d), `/var > 85%`, Longhorn volume health/degraded replicas, NVMe/CPU temp `> 75°C` / `> 85°C`, and at least one LogsQL rule.

## Migration State Transitions

1. **Shadow** — Legacy (`kube-prometheus-stack`, `loki`, `alloy`) + Victoria stack run in parallel; no consumer cutover yet.
2. **Soak** — Target parity (`up`), cardinality/disk growth, backup restore test, and alert test-fire verified.
3. **Cutover** — Radar `prometheusUrl` and Authentik Grafana `internal_host`/selector point to Victoria services.
4. **Decommissioned** — `prometheus-operator-crds` installed, legacy directories deleted, obsolete ArgoCD ignores removed.
