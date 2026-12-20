# Implementation Plan: VictoriaStack Observability Migration

**Branch**: `home-ops-victoria-stack` | **Date**: 2026-12-19 | **Spec**: [spec.md](spec.md)
**Input**: Feature specification from `specs/010-victoria-stack/spec.md`

## Summary

Replace `kube-prometheus-stack` (Prometheus ×2), `loki`, and `alloy` with `victoria-metrics-k8s-stack` (`VMSingle` `50Gi`/`90d`, `VMAgent` ×1, `VMAlert`, bundled Grafana, bundled Alertmanager, `node-exporter`, `kube-state-metrics`, VM operator), `victoria-logs-single` (`VLSingle` `20Gi`/`30d`), and `victoria-logs-collector` (`vlagent` DaemonSet with `1GB` `/var` buffer cap), with **no `vmauth`**. Preserve `monitoring.coreos.com/v1` CRDs via `prometheus-operator-crds` so 15+ upstream Helm charts continue reconciling cleanly via the VM operator Prometheus converter.

## Technical Context

**Platform / Runtime**: Bare-metal 3-node Talos Linux Kubernetes cluster reconciled by ArgoCD (`ApplicationSet` auto-discovers `kubernetes/workloads/observability/*` at sync-wave `4`).
**Primary Dependencies**:

- `victoria-metrics-k8s-stack` `0.100.2` (appVersion `v1.158.0`) — `https://victoriametrics.github.io/helm-charts/`
- `victoria-logs-single` `0.13.15` (appVersion `v1.56.0`) — `https://victoriametrics.github.io/helm-charts/`
- `victoria-logs-collector` `0.3.11` (appVersion `v1.56.0`) — `https://victoriametrics.github.io/helm-charts/`
- `prometheus-operator-crds` `34.0.0` (appVersion `v0.96.0`) — `https://prometheus-community.github.io/helm-charts`
  **Storage**: Longhorn `longhorn-backup` PVCs (`VMSingle` `50Gi`, `VLSingle` `20Gi`), Longhorn `RecurringBackup` to existing SeaweedFS backupstore.
  **Secrets**: Reuses existing 1Password-backed ExternalSecrets (`grafana-admin-creds`, `alertmanager-slack-webhook`).
  **Testing / Validation**: `task lint`, `task dev:validate`, `task dev:validate:ci`, live branch testing via `task dev:start` / `task dev:sync` / `task dev:stop`.
  **Constraints**: No `vmauth`; single-node `VMSingle`/`VLSingle`; `VMAgent` ×1; `vlagent` buffer capped at `1GB` on `/var/lib/vlagent` (node-1 has ~65GB free on `/var`); no public exposure of metrics/log APIs; no plaintext secrets.
  **Scale/Scope**: 3 Talos nodes, ~325–352k active series, 15+ workload charts emitting `monitoring.coreos.com/v1` CRs.

## Constitution Check

*GATE: Checked against `.specify/memory/constitution.md` (v1.0.0) before and after Phase 1 design.*

| Principle                                 | Status | Notes                                                                                                                                            |
| ----------------------------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------------------------------ |
| I. GitOps & Declarative Infrastructure    | PASS   | All manifests live in Git under `kubernetes/workloads/observability/`; no `kubectl apply`.                                                       |
| II. IaC & Reproducibility                 | PASS   | Pinned Helm chart versions + declarative `values.yaml` and `VMRule` CRs.                                                                         |
| III. Template & Bootstrappability         | PASS   | Docs updated (`README.md`, `docs/ARCHITECTURE.md`, `docs/OBSERVABILITY.md`, `docs/RADAR-SETUP.md`).                                              |
| IV. Modular Architecture                  | PASS   | Separate ArgoCD-discovered dirs for metrics stack, logs store, log collector, and CRDs.                                                          |
| V. Code Quality & Readability             | PASS   | Follows repo directory/kustomization conventions; simplified (no `vmauth`, 1× `VMAgent`).                                                        |
| VI. DRY Principles                        | PASS   | Reuses `grafana-admin-creds`, `alertmanager-slack-webhook`, `longhorn-backup`, and `prometheus-operator-crds`; Renovate tracks chart versions.   |
| VII. Observability & Failure Transparency | PASS   | Expands retention (`90d`/`30d`), adds storage/temp/Longhorn-health/log alerts, preserves Slack `#alerts`.                                        |
| VIII. Security & Least Privilege          | PASS   | No plaintext secrets; `node-exporter` keeps `allowPrivilegeEscalation: false`; `vlagent` uses minimal read RBAC; metrics/log APIs internal-only. |
| IX. Testing & Validation                  | PASS   | Every phase verified with `task lint`, `task dev:validate`, and live shadow soak before decommission.                                            |

No constitution violations.

## Project Structure

### Documentation (this feature)

```text
specs/010-victoria-stack/
├── spec.md                              # Feature specification
├── checklists/requirements.md           # Spec quality checklist
├── plan.md                              # This file
├── research.md                          # Phase 0 research & decisions
├── data-model.md                        # Phase 1 resource & state model
├── quickstart.md                        # Phase 1 validation guide
├── contracts/observability-interfaces.md# Phase 1 endpoint & integration contracts
└── tasks.md                             # Next step (/speckit-tasks)
```

### Kubernetes Manifests (repository root)

```text
kubernetes/
├── argocd/
│   ├── applicationset.yaml              # [MODIFY] remove loki ignoreDifferences
│   └── appproject.yaml                  # [MODIFY] remove KPS/loki orphan ignores
└── workloads/
    ├── apps/radar/values.yaml           # [MODIFY] repoint traffic.prometheusUrl → VMSingle
    ├── auth/authentik/
    │   ├── blueprint.yaml               # [MODIFY] repoint Grafana internal_host
    │   └── networkpolicy.yaml           # [MODIFY] update Grafana instance selector
    └── observability/
        ├── victoria-metrics-k8s-stack/  # [NEW] kustomization.yaml, values.yaml, externalsecret.yaml,
        │                                #       vmrule-etcd.yaml, vmrule-longhorn.yaml, vmrule-storage.yaml,
        │                                #       vmrule-logs.yaml, dashboard-longhorn.yaml
        ├── victoria-logs/               # [NEW] kustomization.yaml, values.yaml
        ├── victoria-logs-collector/     # [NEW] kustomization.yaml, values.yaml
        ├── prometheus-operator-crds/    # [NEW] kustomization.yaml
        ├── kube-prometheus-stack/       # [DELETE in Phase 4]
        ├── loki/                        # [DELETE in Phase 4]
        └── alloy/                       # [DELETE in Phase 4]
```

**Structure Decision**: Matches the existing `kubernetes/workloads/observability/<component>/` layout automatically discovered by ArgoCD's `ApplicationSet` at sync-wave `4`.

## Phased Rollout Strategy

1. **Phase 1 — Shadow deploy**: Add `victoria-metrics-k8s-stack`, `victoria-logs`, `victoria-logs-collector`, and `prometheus-operator-crds` (using `ServerSideApply` cleanly alongside KPS CRDs — verify no ownership conflicts in `task dev:validate` / shadow deploy).
2. **Phase 2 — Soak & verification**: Verify `up` parity, cardinality/disk growth vs `50Gi`/`20Gi`, `vlagent` `1GB` cap, backup restore test, and synthetic Alertmanager → Slack `#alerts` test.
3. **Phase 3 — Cutover consumers**: Update `radar/values.yaml`, `authentik/blueprint.yaml`, and `authentik/networkpolicy.yaml` to the verified rendered Service names/labels.
4. **Phase 4 — Decommission & docs**: Delete `kube-prometheus-stack/`, `loki/`, `alloy/`; clean up `appproject.yaml` and `applicationset.yaml`; update docs (`README.md`, `docs/ARCHITECTURE.md`, `docs/OBSERVABILITY.md`, `docs/RADAR-SETUP.md`, `docs/VICTORIA-STACK.md`).

## Complexity Tracking

No constitution violations to justify. Removing `vmauth`, keeping 1× `VMAgent`, and bundling Grafana via `victoria-metrics-k8s-stack` all reduce complexity relative to the initial proposal.
