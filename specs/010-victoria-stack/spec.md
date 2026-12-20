# Feature Specification: VictoriaStack Observability Migration

**Feature Branch**: `010-victoria-stack`
**Created**: 2026-12-19
**Status**: Draft
**Input**: Migrate cluster observability from Prometheus/Loki/Alloy to a simplified VictoriaStack (`victoria-metrics-k8s-stack`, `victoria-logs-single`, and `vlagent`), removing `vmauth` and Alloy, keeping bundled Grafana/Alertmanager/exporters and Radar integration, using right-sized starting PVCs (`50Gi` metrics / `20Gi` logs), and preserving existing monitoring CRDs so all workload charts remain healthy.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Longer Metrics Retention With Lower Footprint (Priority: P1)

As a homelab operator, I want cluster metrics stored more efficiently on persistent storage so that I get 90 days of historical visibility (up from 30 days) without increasing storage cost or running duplicate heavyweight database replicas.

**Why this priority**: Storage footprint and short retention on the 3-node bare-metal cluster are the primary motivation for migrating off the legacy metrics backend.

**Independent Test**: Deploy the new metrics backend alongside the existing stack, scrape the same cluster targets in parallel, verify target parity (`up`), and measure active series count and disk growth rate over a soak period.

**Acceptance Scenarios**:

1. **Given** the new metrics backend and scraper are deployed alongside the existing stack, **When** a scrape interval completes, **Then** every active scrape job (nodes, control plane, etcd, CNI/Hubble, storage, ingress, databases, and apps) reports healthy targets matching the legacy backend.
2. **Given** metrics have been ingested over a soak period, **When** storage utilization is inspected, **Then** the 50Gi starting volume holds metrics within budget for 90-day retention (or provides measured growth data to justify an online expansion).
3. **Given** an operator opens the metrics dashboard UI, **When** they inspect historical node, workload, and Longhorn storage trends, **Then** existing dashboards render accurately with no missing panels.

______________________________________________________________________

### User Story 2 - Unified Log Ingestion & Alerting With Bounded Node Disk (Priority: P1)

As a homelab operator, I want pod logs collected from every node (including control-plane nodes) into a single lightweight log store with 30-day retention and explicit per-node disk buffer caps, so that I can search logs reliably and alert on log patterns without risking exhaustion of `/var` on the tightest node.

**Why this priority**: Node-1's `/var` partition has limited free space (~65GB free), and the current log store only retains 7 days of logs with no log-based alerting.

**Independent Test**: Deploy the log backend and node log collector, verify logs appear from all nodes including control plane, briefly stop the log backend to confirm the collector buffer stays within its configured cap, and verify log streaming resumes without gaps after restart.

**Acceptance Scenarios**:

1. **Given** the log collector runs on every node with control-plane tolerations, **When** workloads emit logs, **Then** logs are queryable by namespace, pod, and container within seconds.
2. **Given** the log backend is temporarily unreachable, **When** workloads continue emitting logs, **Then** the collector's on-disk buffer never exceeds its configured 1GB cap on any node.
3. **Given** the log backend returns to healthy status, **When** the collector flushes its checkpointed buffer, **Then** queued logs are ingested with no permanent gap.
4. **Given** an error log pattern matches a configured log alert rule, **When** the rule evaluates, **Then** a notification is delivered through the alerting pipeline to Slack `#alerts` and resolves when the condition clears.

______________________________________________________________________

### User Story 3 - Continuous Dashboards, Alerting, and Debugging Integration (Priority: P1)

As a homelab operator, I want Grafana dashboards (including a Longhorn storage dashboard), Slack alerting, Authentik SSO access, and Radar rightsizing/MCP queries to continue working seamlessly against the new backends.

**Why this priority**: Breaking dashboards, SSO, alerting, or Radar debugging tools would degrade day-to-day cluster operations.

**Independent Test**: Access Grafana through Authentik SSO, verify all sidecar-discovered dashboards plus the Longhorn dashboard load with live data, test-fire a synthetic alert to Slack `#alerts` (including resolution), and confirm Radar returns workload rightsizing and resource metrics.

**Acceptance Scenarios**:

1. **Given** an authenticated admin opens Grafana via SSO, **When** they open existing cluster dashboards and the Longhorn storage dashboard, **Then** both metrics and log panels return live data.
2. **Given** an alert fires (including new storage, `/var` ephemeral disk, Longhorn volume health, and temperature rules), **When** the alert manager processes it, **Then** Slack `#alerts` receives the firing notification and a subsequent resolved notification when cleared; the `Watchdog` alert remains routed to null.
3. **Given** Radar is pointed at the new metrics backend, **When** an operator or agent queries workload metrics and rightsizing recommendations, **Then** responses match live cluster usage without requiring an auth proxy in-cluster.

______________________________________________________________________

### User Story 4 - Zero-Regression Decommission of Legacy Stack (Priority: P2)

As a homelab operator, I want the legacy metrics, logging, and log-shipping components cleanly removed once the soak period passes, with no orphaned ArgoCD warnings and no breakage to the 15+ workload charts that emit monitoring CRDs.

**Why this priority**: Running two observability stacks indefinitely wastes resources; removing the legacy stack safely completes the migration.

**Independent Test**: After removing the legacy directories, verify ArgoCD reports zero sync errors and zero orphaned resource warnings across all namespaces, and verify all workload charts emitting `ServiceMonitor`, `PodMonitor`, or `PrometheusRule` resources continue to reconcile cleanly.

**Acceptance Scenarios**:

1. **Given** the legacy metrics stack is deleted, **When** ArgoCD reconciles all applications across the cluster, **Then** every chart that declares monitoring custom resources reconciles cleanly and remains actively scraped.
2. **Given** the legacy directories and obsolete ArgoCD ignore entries are removed, **When** repository validation checks run offline, **Then** all formatting, rendering, and schema checks pass.

______________________________________________________________________

### Edge Cases

- What happens when a workload Helm chart emits `ServiceMonitor`, `PodMonitor`, or `PrometheusRule` CRs after `kube-prometheus-stack` is removed? The `monitoring.coreos.com/v1` CRDs must remain managed independently and automatically converted by the operator so scraping and rules continue uninterrupted.
- What happens when `hp-elitedesk-800-g6-1` experiences temporary log backend downtime? The collector's disk buffer is capped at 1GB on `/var/lib/vlagent` so node disk pressure is prevented.
- What happens if both the legacy and new alerting pipelines evaluate rules simultaneously during the shadow soak? Alert routing or silencing prevents noisy duplicate Slack notifications until cutover.
- What happens if single-node metrics or logs storage is lost? Backups of the persistent volumes (verified via one restore test during the shadow phase) provide the recovery path.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The observability stack MUST replace the 2-replica legacy metrics store with a single-node metrics backend configured for 90-day retention on a 50Gi starting `longhorn-backup` PVC (expandable if soak measurements require).
- **FR-002**: The observability stack MUST use a single metrics scraper (`VMAgent` replica count 1) covering all currently active targets, including static control-plane etcd endpoints (`:2381`).
- **FR-003**: The observability stack MUST deploy the full bundled stack chart (including bundled Grafana, Alertmanager, node-exporter, kube-state-metrics, and operator) without an in-cluster authentication proxy (`vmauth`).
- **FR-004**: The observability stack MUST replace Loki with a single-node log backend configured for 30-day retention on a 20Gi starting `longhorn-backup` PVC (expandable if soak measurements require).
- **FR-005**: The observability stack MUST replace Alloy with a node-level log collector (`vlagent`) running on all nodes (including control-plane tolerations) with read-only `/var/log`, persistent checkpoints at `/var/lib/vlagent`, and an explicit disk buffer cap of `1GB`.
- **FR-006**: The observability stack MUST reuse existing 1Password-backed ExternalSecrets for Grafana admin credentials and Alertmanager Slack webhook configuration — no plaintext secrets committed to Git.
- **FR-007**: Grafana MUST preserve sidecar dashboard discovery (`grafana_dashboard: "1"`, `searchNamespace: ALL`), configure the new metrics and log backends as datasources, and include the community Longhorn storage dashboard (`22705`).
- **FR-008**: Alerting MUST preserve existing `etcd`, `longhorn`, and app alert rules plus `Watchdog` → `null` routing, and MUST add:
  - 30-day PVC fill forecast alert (`predict_linear`)
  - Node `/var` ephemeral disk `> 85%` alert
  - Longhorn volume health / degraded replica alert
  - NVMe/CPU temperature warn `> 75°C` and critical `> 85°C` alerts
  - At least one log-based alert evaluated against the log backend (e.g., OOMKilled or cert-manager errors)
- **FR-009**: The cluster MUST retain `monitoring.coreos.com/v1` CRDs independently before removing `kube-prometheus-stack`, and the operator MUST convert existing `ServiceMonitor`, `PodMonitor`, and `PrometheusRule` CRs automatically.
- **FR-010**: Cross-namespace consumers MUST be updated to point at the new services/labels:
  - Radar `traffic.prometheusUrl` → new metrics backend Service
  - Authentik blueprint internal host and NetworkPolicy selector → new Grafana Service and labels
- **FR-011**: Obsolete ArgoCD orphan-ignore and `ignoreDifferences` entries for `kube-prometheus-stack` and `loki` MUST be removed during decommission.
- **FR-012**: Documentation (`README.md`, `docs/ARCHITECTURE.md`, `docs/OBSERVABILITY.md`, `docs/RADAR-SETUP.md`, and `docs/VICTORIA-STACK.md`) MUST be updated to reflect the implemented stack.

### Key Entities

- **Metrics Store**: Single-node persistent time-series store holding 90 days of cluster/app metrics.
- **Log Store**: Single-node persistent log store holding 30 days of Kubernetes pod logs.
- **Metrics Scraper**: Single-instance scrape agent collecting metrics from all discovered and static targets.
- **Log Collector**: Node-level DaemonSet shipping container logs with bounded local checkpoint buffering.
- **Alert Rules & Manager**: Metrics and log-based alert rules evaluated and routed to Slack `#alerts` (or `null` for `Watchdog`).
- **Dashboards & Consumers**: Bundled Grafana (via Authentik SSO), Radar rightsizing/MCP queries, and community Longhorn dashboard.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of scrape jobs active on the legacy backend report healthy targets on the new backend during the shadow soak.
- **SC-002**: Metrics retention increases from 30 days to 90 days and log retention increases from 7 days to 30 days, starting on 50Gi and 20Gi persistent volumes respectively.
- **SC-003**: Log collector disk buffer on every node stays at or below 1GB during simulated log-backend downtime and resumes without permanent log loss.
- **SC-004**: 100% of pre-existing dashboards plus the Longhorn storage dashboard render live data, and Radar returns workload rightsizing metrics without error.
- **SC-005**: A synthetic test alert triggers both firing and resolved messages in Slack `#alerts`, while `Watchdog` produces zero Slack messages.
- **SC-006**: One backup restore test into a scratch volume succeeds before decommissioning the legacy stack.
- **SC-007**: After decommission, all repository validation checks pass and ArgoCD reports zero sync errors and zero orphaned resource warnings related to observability across all namespaces.

## Assumptions & Out of Scope

- **Accepted tradeoff**: Moving from 2× Prometheus replicas to 1× single-node metrics backend trades HA for lower resource footprint; backups provide recovery.
- **No `vmauth`**: In-cluster services communicate over internal cluster DNS protected by existing network policies. No public exposure of metrics or log APIs is introduced.
- **Out of scope (follow-up PR)**: `smartctl-exporter` (NVMe SMART health), ArgoCD metrics scraping, `VMProbe` blackbox checks, `VictoriaTraces`, `vmanomaly`, and Victoria MCP servers.
- **Backup method**: Either Longhorn `RecurringBackup` on the `longhorn-backup` PVCs (default, zero extra CronJob) or `vmbackup` to SeaweedFS S3; final choice documented during implementation planning.
