# Research: VictoriaStack Observability Migration

**Feature**: `010-victoria-stack`
**Date**: 2026-12-19

## 1. Helm Chart Selection & Pinned Versions

- **Decision**: Use official Helm charts from `https://victoriametrics.github.io/helm-charts/` and `https://prometheus-community.github.io/helm-charts`:
  - `victoria-metrics-k8s-stack` `0.100.2` (appVersion `v1.158.0`)
  - `victoria-logs-single` `0.13.15` (appVersion `v1.56.0`)
  - `victoria-logs-collector` `0.3.11` (appVersion `v1.56.0`)
  - `prometheus-operator-crds` `34.0.0` (appVersion `v0.96.0`)
- **Rationale**:
  - `victoria-metrics-k8s-stack` bundles `victoria-metrics-operator`, `VMSingle`, `VMAgent`, `VMAlert`, `VMAlertmanager` (or Alertmanager), `Grafana`, `prometheus-node-exporter`, `kube-state-metrics`, and maintained default `VMRule`s + dashboards in one Renovate-managed chart version.
  - `victoria-logs-collector` is the purpose-built DaemonSet chart using `vlagent` for Kubernetes pod log collection, replacing Alloy with minimal config.
  - `prometheus-operator-crds` guarantees `monitoring.coreos.com/v1` CRDs remain installed after deleting `kube-prometheus-stack`.
- **Alternatives considered**:
  - Deploying `victoria-metrics-operator` + separate standalone `grafana`, `alertmanager`, `node-exporter`, and `kube-state-metrics` charts: more manifest boilerplate and Renovate churn for no meaningful benefit since bundling Grafana is acceptable.
  - Keeping Alloy pointing at VictoriaLogs: lower migration risk, but explicitly rejected by operator preference to remove Alloy.
  - Adding `vmauth`: adds token/ExternalSecret management overhead without public API exposure; rejected in favor of in-cluster DNS + existing network policies.

## 2. CRD Continuity (`monitoring.coreos.com/v1`)

- **Decision**: Install `prometheus-operator-crds` as a standalone ArgoCD-discovered app under `kubernetes/workloads/observability/prometheus-operator-crds/` and keep the VictoriaMetrics Operator Prometheus converter enabled (`disable_prometheus_converter: false`).
- **Rationale**: Repo audit found 15+ Helm charts emitting `ServiceMonitor`, `PodMonitor`, or `PrometheusRule` CRs (`longhorn`, `cert-manager`, `cloudflare-dns`, `cloudflare-tunnel`, `envoy-gateway`, `reloader`, `metrics-server`, `cilium`, `snapshot-controller`, `external-secrets`, `camply`, `camply-dev`, `echo`, `ntfy`, `spegel`). Removing `kube-prometheus-stack` without `prometheus-operator-crds` would break reconciliation for those charts.
- **Alternatives considered**: Manually rewriting every upstream chart's values to disable `serviceMonitor` and replacing them with `VMServiceScrape` manifests — high maintenance and violates DRY.

## 3. Replication, Sizing & Disk Guardrails

- **Decision**:
  - `VMSingle`: 1 replica, `50Gi` `longhorn-backup` PVC, `retentionPeriod: "90d"`.
  - `VMAgent`: 1 replica (`selectAllByDefault: true`, static `etcd` scrape on `:2381`).
  - `VLSingle`: 1 replica, `20Gi` `longhorn-backup` PVC, `retentionPeriod: "30d"`.
  - `vlagent` (`victoria-logs-collector`): DaemonSet with control-plane tolerations, read-only `/var/log`, `/var/lib/vlagent` hostPath for checkpoints/buffers, and `-remoteWrite.maxDiskUsagePerURL=1GB`.
- **Rationale**:
  - `VMSingle` is already single-node, so 2× `VMAgent` adds dedup complexity without removing the single-node SPOF.
  - Starting PVCs at `50Gi` / `20Gi` avoids over-allocating before shadow measurements; Longhorn PVCs expand online easily if Phase 2 growth exceeds budget (shrinking is painful).
  - Node-1 (`hp-elitedesk-800-g6-1`) has only ~65GB free on `/var`; capping `vlagent` at `1GB` prevents disk pressure during backend outages.
- **Alternatives considered**: `100Gi` / `50Gi` upfront PVCs (rejected: larger than current stack before measuring compression); `VMAgent` ×2 (rejected: unnecessary complexity).

## 4. Backup Strategy

- **Decision**: Use Longhorn `longhorn-backup` StorageClass (`RecurringBackup` to the existing SeaweedFS backupstore) on `VMSingle` and `VLSingle` PVCs.
- **Rationale**: Reuses the cluster's existing backup pipeline with zero additional CronJob manifests or credentials; do **not** run `vmbackup` in parallel with Longhorn RecurringBackup. Perform one scratch-PVC restore test during the shadow soak.
- **Alternatives considered**: Nightly `vmbackup` CronJob to SeaweedFS S3 (viable later if application-consistent snapshots are ever needed).

## 5. Cross-Namespace Integration Inventory

Audit of `kubernetes/` identified exact references requiring updates at cutover:

- `kubernetes/workloads/apps/radar/values.yaml` (line 75): `traffic.prometheusUrl`
- `kubernetes/workloads/auth/authentik/blueprint.yaml` (line 380): Grafana `internal_host`
- `kubernetes/workloads/auth/authentik/networkpolicy.yaml` (line 102): Grafana pod selector (`app.kubernetes.io/instance`)
- `kubernetes/argocd/appproject.yaml` (lines 34–64): obsolete orphan-ignore entries for `kube-prometheus-stack-admission`, `prometheus-kube-prometheus-stack-prometheus-db-*`, and `ServiceMonitor/loki`
- `kubernetes/argocd/applicationset.yaml` (lines 64–81): obsolete `ignoreDifferences` stanza for `StatefulSet/loki`
