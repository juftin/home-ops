# Quickstart Validation Guide: VictoriaStack Migration

**Feature**: `010-victoria-stack`
**Date**: 2026-12-19

Use this guide to validate each phase before proceeding to the next. See [contracts/observability-interfaces.md](contracts/observability-interfaces.md) for endpoint details and [data-model.md](data-model.md) for resource sizing.

## Prerequisites

- Work inside the isolated worktree: `cd worktrees/home-ops-victoria-stack`
- Local `age.key` and `kubeconfig` symlinked (done by `task dev:worktree:create`).
- Always restore ArgoCD refs with `task dev:stop` when finished testing on the live cluster.

## 1. Offline Validation (Every Phase)

```bash
task lint             # yamlfmt, mdformat, pre-commit
task dev:validate     # kustomize + helm + SOPS render
task dev:validate:ci  # CI parity check before PR
```

Expected: zero formatting diffs on second `task lint`, zero render or schema errors on `task dev:validate` / `task dev:validate:ci`.

## 2. Live Shadow Verification (Phases 1–2)

Start branch testing:

```bash
task dev:start
```

1. **Pod health**: Confirm all new pods in `observability` (`vmsingle`, `vmagent`, `vmalert`, `vmalertmanager`, `grafana`, `victoria-logs-single`, `victoria-logs-collector`) reach `Running`/`Ready`.
2. **Metrics parity & cardinality**: Port-forward `VMSingle` (`8428`) and open `/vmui` and `/tsdb-status`. Confirm `up` parity per job matches Prometheus (including `etcd` on `:2381`). Measure active series and daily disk growth against the `50Gi` PVC.
3. **Logs ingestion & buffer cap**: Port-forward `VLSingle` (`9428`) and query `kubernetes.pod_namespace:*` from all 3 nodes. Briefly scale `VLSingle` to `0`, confirm `/var/lib/vlagent` on nodes stays `<= 1GB`, scale back to `1`, and verify no permanent log gap.
4. **Backup restore test**: Restore one Longhorn backup of the `VMSingle` PVC to a scratch PVC and confirm data integrity.
5. **Alerting**: Confirm `VMAlert` evaluates all `VMRule`s with zero errors. Test-fire a synthetic alert to Slack `#alerts`, confirm firing + resolved notifications, and verify `Watchdog` sends nothing.

## 3. Cutover Verification (Phase 3)

1. Open Grafana via Authentik SSO; confirm existing dashboards and Longhorn `22705` render live metrics, and VictoriaLogs datasource returns logs.
2. Connect Radar MCP (`kubectl --kubeconfig kubeconfig port-forward -n radar svc/radar 9280:9280`) and run `get_rightsizing` + `top_resources` against `VMSingle`.

## 4. Decommission Verification (Phase 4)

1. Confirm `prometheus-operator-crds` owns `monitoring.coreos.com/v1` CRDs and all 15+ workload charts emitting `ServiceMonitor`/`PodMonitor`/`PrometheusRule` sync cleanly in ArgoCD.
2. Confirm zero ArgoCD sync errors and zero orphaned resource warnings across all namespaces.
3. Run `task dev:stop` to reset ArgoCD refs back to `main`.
