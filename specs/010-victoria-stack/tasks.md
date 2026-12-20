# Tasks: VictoriaStack Observability Migration

**Input**: Design documents from `specs/010-victoria-stack/`
**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md), [research.md](research.md), [data-model.md](data-model.md), [contracts/observability-interfaces.md](contracts/observability-interfaces.md), [quickstart.md](quickstart.md)

**Organization**: Tasks are grouped by user story (`[US1]`–`[US4]`) so each slice is independently testable and follows the phased reversible migration strategy.

## Format: `[ID] [P?] [Story?] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Maps task to its user story (`[US1]`, `[US2]`, `[US3]`, `[US4]`)
- All paths are relative to the worktree root (`worktrees/home-ops-victoria-stack`)

______________________________________________________________________

## Phase 1: Setup & Pre-Flight Checks

**Purpose**: Ensure the isolated worktree is ready and verify chart/CRD defaults before authoring manifests.

- [x] T001 Verify worktree `worktrees/home-ops-victoria-stack` is on branch `home-ops-victoria-stack` with `age.key` and `kubeconfig` symlinked
- [x] T002 Inspect default values and rendered Service names for `victoria-metrics-k8s-stack` `0.100.2`, `victoria-logs-single` `0.13.15`, and `victoria-logs-collector` `0.3.11` using `helm show values`

______________________________________________________________________

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Ensure CRD continuity (`monitoring.coreos.com/v1`) and prepare shared directory structure before deploying the Victoria stack.

- [x] T003 [P] Create `kubernetes/workloads/observability/prometheus-operator-crds/kustomization.yaml` pinning `prometheus-operator-crds` chart `34.0.0` from `https://prometheus-community.github.io/helm-charts` (`includeCRDs: true`)
- [x] T004 [P] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/externalsecret.yaml` reusing `grafana-admin-creds` and `alertmanager-slack-webhook` ExternalSecrets (no plaintext secrets committed; keep existing `kube-prometheus-stack/externalsecret.yaml` until Phase 6 decommission)

**Checkpoint**: Shared CRD management and ExternalSecret references are ready.

______________________________________________________________________

## Phase 3: User Story 1 — Longer Metrics Retention With Lower Footprint (Priority: P1) 🎯 MVP

**Goal**: Deploy `victoria-metrics-k8s-stack` (`VMSingle` `50Gi`/`90d`, `VMAgent` ×1, `VMAlert`, bundled Grafana, bundled Alertmanager, `node-exporter`, `kube-state-metrics`, VM operator) alongside the legacy stack and verify target parity and disk growth.

**Independent Test**: Run `task lint && task dev:validate`, deploy shadow stack via `task dev:start`, port-forward `VMSingle` (`:8428`), and verify `up` target parity per job matches Prometheus (including `etcd` on `:2381`) and inspect `/tsdb-status` against the `50Gi` PVC.

- [x] T005 [P] [US1] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/kustomization.yaml` pinning `victoria-metrics-k8s-stack` chart `0.100.2` from `https://victoriametrics.github.io/helm-charts/` (`releaseName: victoria-metrics-k8s-stack`, `namespace: observability`, `includeCRDs: true`)
- [x] T006 [US1] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/values.yaml` configuring: `VMSingle` (1 replica, `retentionPeriod: "90d"`, `storageClassName: longhorn-backup`, `storage: 50Gi`), `VMAgent` (1 replica, `selectAllByDefault: true`, static `etcd` scrape for `192.168.1.{55,179,154}:2381`), `VMAlert` enabled, `victoria-metrics-operator` with `disable_prometheus_converter: false`, `prometheus-node-exporter` with `allowPrivilegeEscalation: false`, `kube-state-metrics` enabled, `kubeEtcd`/`kubeProxy` disabled, bundled `alertmanager` (1 replica, secret `alertmanager-slack-webhook`, `Watchdog` → `null`, `send_resolved: true`), and bundled `grafana` (`admin.existingSecret: grafana-admin-creds`, sidecar `grafana_dashboard: "1"`, `searchNamespace: ALL`, default VM datasource + VictoriaLogs datasource plugin)
- [x] T007 [US1] Run `task lint` and `task dev:validate` to confirm rendered Service names (`VMSingle`, `Grafana`, `Alertmanager`) and update `specs/010-victoria-stack/contracts/observability-interfaces.md` if any rendered name differs
- [X] T008 [US1] Verify live shadow deployment via `task dev:start`: confirm `vmsingle`, `vmagent`, `vmalert`, `vmalertmanager`, and `grafana` pods reach `Running`/`Ready` in `observability`
- [X] T009 [US1] Verify `up` parity per job (nodes, control plane, etcd, Cilium/Hubble, Longhorn, Envoy, CNPG, apps) against Prometheus and record `/tsdb-status` active series and daily disk growth rate
- [ ] T010 [US1] Perform one Longhorn backup restore test of the `VMSingle` PVC to a scratch PVC and verify data integrity before decommission

**Checkpoint**: User Story 1 MVP is live in shadow mode with verified parity and backup recoverability.

______________________________________________________________________

## Phase 4: User Story 2 — Unified Log Ingestion & Alerting With Bounded Node Disk (Priority: P1)

**Goal**: Deploy `victoria-logs-single` (`20Gi`/`30d`) and `victoria-logs-collector` (`vlagent` DaemonSet with `1GB` `/var` buffer cap), replacing Alloy, and enable LogsQL alerting via `VMAlert`.

**Independent Test**: Verify logs from all 3 nodes (including control plane) appear under `kubernetes.pod_namespace`, `kubernetes.pod_name`, and `kubernetes.container_name`; briefly scale `VLSingle` to `0` and confirm `/var/lib/vlagent` stays `<= 1GB`, then restore and verify no permanent log gap.

- [x] T011 [P] [US2] Create `kubernetes/workloads/observability/victoria-logs/kustomization.yaml` pinning `victoria-logs-single` chart `0.13.15` from `https://victoriametrics.github.io/helm-charts/` (`releaseName: victoria-logs-single`, `namespace: observability`)
- [x] T012 [P] [US2] Create `kubernetes/workloads/observability/victoria-logs/values.yaml` configuring 1 replica, `retentionPeriod: "30d"`, and `persistentVolume` (`enabled: true`, `storageClassName: longhorn-backup`, `size: 20Gi`)
- [x] T013 [P] [US2] Create `kubernetes/workloads/observability/victoria-logs-collector/kustomization.yaml` pinning `victoria-logs-collector` chart `0.3.11` from `https://victoriametrics.github.io/helm-charts/` (`releaseName: victoria-logs-collector`, `namespace: observability`)
- [x] T014 [P] [US2] Create `kubernetes/workloads/observability/victoria-logs-collector/values.yaml` configuring DaemonSet with control-plane tolerations, read-only `/var/log`, hostPath `/var/lib/vlagent`, explicit `-remoteWrite.maxDiskUsagePerURL=1GB`, minimal read RBAC (`pods`, `nodes`, `namespaces`), and destination `http://victoria-logs-single-server.observability.svc.cluster.local:9428`
- [x] T015 [P] [US2] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/vmrule-logs.yaml` defining at least one LogsQL alert rule (e.g., OOMKilled events / cert-manager errors) evaluated by `VMAlert` against `VLSingle`
- [x] T016 [US2] Wire `vmrule-logs.yaml` into `kubernetes/workloads/observability/victoria-metrics-k8s-stack/kustomization.yaml` and run `task lint && task dev:validate`
- [X] T017 [US2] Verify live log ingestion from all 3 nodes via `VLSingle` (`:9428`), test bounded `<= 1GB` buffer during a brief `VLSingle` scale-to-0 outage, and confirm checkpoint resume with no gap

**Checkpoint**: Metrics and logs backends are both live and verified in shadow mode.

______________________________________________________________________

## Phase 5: User Story 3 — Continuous Dashboards, Alerting, and Debugging Integration (Priority: P1)

**Goal**: Port custom `etcd`/`longhorn` alert rules, add new storage/temperature alert rules, add Longhorn dashboard `22705`, verify Slack `#alerts` end-to-end, and cut over Radar and Authentik to the new services.

**Independent Test**: Open bundled Grafana via Authentik SSO and verify existing + Longhorn `22705` dashboards and VictoriaLogs queries return live data; test-fire a synthetic alert to Slack `#alerts` (firing + resolved, `Watchdog` → `null`); verify Radar MCP (`get_rightsizing`, `top_resources`) returns metrics from `VMSingle`.

- [x] T018 [P] [US3] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/vmrule-etcd.yaml` porting `kubernetes/workloads/observability/kube-prometheus-stack/prometheusrule-etcd.yaml`
- [x] T019 [P] [US3] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/vmrule-longhorn.yaml` porting `kubernetes/workloads/observability/kube-prometheus-stack/prometheusrule-longhorn.yaml`
- [x] T020 [P] [US3] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/vmrule-storage.yaml` adding PVC fill forecast (`predict_linear`, 30d horizon), node `/var` ephemeral disk `> 85%`, Longhorn volume health/degraded replica count, and NVMe/CPU temperature warn `> 75°C` / critical `> 85°C` alerts
- [x] T021 [P] [US3] Create `kubernetes/workloads/observability/victoria-metrics-k8s-stack/dashboard-longhorn.yaml` ConfigMap labeled `grafana_dashboard: "1"` with community Longhorn dashboard `22705`
- [x] T022 [US3] Add `vmrule-etcd.yaml`, `vmrule-longhorn.yaml`, `vmrule-storage.yaml`, and `dashboard-longhorn.yaml` to `kubernetes/workloads/observability/victoria-metrics-k8s-stack/kustomization.yaml`
- [x] T023 [P] [US3] Update `kubernetes/workloads/apps/radar/values.yaml` (line 75) to point `traffic.prometheusUrl` at the verified `VMSingle` Service URL on port `8428`
- [x] T024 [P] [US3] Update `kubernetes/workloads/auth/authentik/blueprint.yaml` (line 380) `internal_host` to the verified bundled Grafana Service URL on port `80`
- [x] T025 [P] [US3] Update `kubernetes/workloads/auth/authentik/networkpolicy.yaml` (line 102) pod selector to match the bundled Grafana release label (`app.kubernetes.io/instance: victoria-metrics-k8s-stack`)
- [ ] T026 [US3] Run `task lint && task dev:validate`, push via `task dev:sync`, and verify: Grafana via Authentik SSO (incl. Longhorn `22705` + VictoriaLogs datasource), synthetic Slack `#alerts` firing + resolved notification (`Watchdog` silent), and Radar MCP `get_rightsizing` + `top_resources`

**Checkpoint**: All dashboards, alerts, SSO, and Radar debugging run cleanly against VictoriaStack.

______________________________________________________________________

## Phase 6: User Story 4 — Zero-Regression Decommission of Legacy Stack (Priority: P2)

**Goal**: Remove `kube-prometheus-stack`, `loki`, and `alloy` and clean up obsolete ArgoCD ignores without breaking any of the 15+ workload charts emitting `monitoring.coreos.com/v1` CRDs.

**Independent Test**: Run `task lint && task dev:validate && task dev:validate:ci`, sync via ArgoCD, confirm zero sync errors and zero orphaned resource warnings across all namespaces, and verify workload charts emitting `ServiceMonitor`/`PodMonitor`/`PrometheusRule` remain actively scraped.

- [X] T027 [US4] Delete legacy directories `kubernetes/workloads/observability/kube-prometheus-stack/`, `kubernetes/workloads/observability/loki/`, and `kubernetes/workloads/observability/alloy/`
- [X] T028 [P] [US4] Update `kubernetes/argocd/appproject.yaml` to remove obsolete orphan-ignore entries for `kube-prometheus-stack-admission`, `prometheus-kube-prometheus-stack-prometheus-db-*`, and `ServiceMonitor/loki`
- [X] T029 [P] [US4] Update `kubernetes/argocd/applicationset.yaml` to remove the obsolete `ignoreDifferences` stanza for `StatefulSet/loki`
- [X] T030 [US4] Run `task lint`, `task dev:validate`, and `task dev:validate:ci` and verify zero formatting, render, or Kubeconform schema errors
- [ ] T031 [US4] Verify on live cluster that `prometheus-operator-crds` owns `monitoring.coreos.com/v1` CRDs, all 15+ workload charts reconcile cleanly with zero orphaned ArgoCD warnings, and run `task dev:stop` to restore ArgoCD refs to `main`

**Checkpoint**: Legacy stack is fully decommissioned with zero regressions.

______________________________________________________________________

## Phase 7: Polish & Documentation

**Purpose**: Align repository documentation with the implemented stack and prepare for PR.

- [X] T032 [P] Update `README.md` components/observability section to reflect `victoria-metrics-k8s-stack`, `victoria-logs-single`, `victoria-logs-collector`, and `prometheus-operator-crds`
- [X] T033 [P] Update `docs/ARCHITECTURE.md` namespaces/observability layer documentation
- [X] T034 [P] Update `docs/OBSERVABILITY.md` and `docs/RADAR-SETUP.md` (Service URLs, LogsQL query fields, retention, backup method)
- [ ] T035 [P] Update `docs/VICTORIA-STACK.md` status from proposal to implemented (referencing `specs/010-victoria-stack/`)
- [X] T036 Run final `task lint && task dev:validate && task dev:validate:ci`

______________________________________________________________________

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)** → **Foundational (Phase 2)** → **US1 (Phase 3)**, **US2 (Phase 4)** can proceed in parallel once Phase 2 completes
- **US3 (Phase 5)** depends on **US1** (for `VMSingle` + Grafana + `VMAlert` Service names) and **US2** (for `VLSingle` datasource)
- **US4 (Phase 6)** depends on **US1**, **US2**, and **US3** live soak/verification passing
- **Polish (Phase 7)** runs after **US4** (or alongside final PR prep)

### Parallel Opportunities

- Phase 2: `T003` and `T004` can run in parallel.
- Phase 4 (US2): `T011`, `T012`, `T013`, `T014`, and `T015` touch separate files and can run in parallel.
- Phase 5 (US3): `T018`, `T019`, `T020`, `T021`, `T023`, `T024`, and `T025` touch separate files and can run in parallel.
- Phase 6 (US4): `T028` and `T029` can run in parallel.
- Phase 7 (Polish): `T032`–`T035` can run in parallel.

### Suggested MVP Scope

**Phases 1–3 (`T001`–`T010`)** deliver a complete shadow VictoriaMetrics deployment with verified `up` parity and backup recoverability before touching logs, consumers, or legacy workloads.

______________________________________________________________________

## Phase 8: Convergence

- [x] T037 Prevent duplicate Slack `#alerts` notifications during the shadow soak (e.g., route shadow `victoria-metrics-k8s-stack` Alertmanager to `"null"` or silence duplicate alerts until Phase 6 cutover) per `spec: Edge Cases` (`partial`)
- [x] T038 Verify existing `docs/OBSERVABILITY.md` body sections match the new stack: replace legacy `serviceMonitorSelectorNilUsesHelmValues`/etcd-disabled text and `Loki + Alloy` (`loki:3100/loki/api/v1/push`) section with VictoriaMetrics (`selectAllByDefault: true`, static `etcd` `:2381`), VictoriaLogs (`:9428`), `vlagent` (`kubernetes.pod_namespace`, `kubernetes.pod_name`, `kubernetes.container_name`, `1GB` cap), and `longhorn-backup` RecurringBackup details per `FR-012` (`partial`)
- [x] T039 Update remaining legacy observability references in `README.md` (Wave 4 Mermaid diagram line 75, Observability & Cluster UI bullets line 106, and docs index line 147) per `FR-012` (`partial`)
- [x] T040 Update `docs/ARCHITECTURE.md` line 274 reference from `kube-prometheus-stack` to `victoria-metrics-k8s-stack` for `prometheus-node-exporter` per `FR-012` (`partial`)
- [x] T041 Review and justify/verify the dedicated `vmalert-logs` `VMAlert` CR in `kubernetes/workloads/observability/victoria-metrics-k8s-stack/vmalert-logs.yaml` (required so `type: vlogs` `VMRule`s evaluate against `VLSingle:9428` while metrics `VMAlert` excludes `vmalert: logs`) per `plan.md` / `FR-008` (`unrequested`)
- [x] T042 Run `task dev:validate` (full SOPS decryption with symlinked `age.key`, not only `--offline` placeholders) and verify zero errors per `Constitution IX` (`partial`)
