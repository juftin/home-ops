# Implementation Plan: Migrate Ubuntu Media Host to a Talos Worker

**Branch**: `recover-codex-session` (current worktree) | **Date**: 2026-12-31 | **Spec**: [spec.md](spec.md)

## Summary

The full source guide, including command examples and caveats, is retained in [source-guide.md](source-guide.md).

Inventory the existing juftin/homelab host and cluster, protect and verify application state, migrate media to a ZFS mirror with explicit approvals, join the machine as a Talos worker, and restore the media services through this repository's GitOps workflow. This is a conditional implementation plan: no disk, storage class, service inventory or recovery option is accepted from the guide without discovery.

## Technical Context

**Platform**: Ubuntu/Compose source; Talos worker in an existing 3-node control-plane Kubernetes cluster (`hp-elitedesk-800-g6-{1,2,3}`). Repository pins `talosVersion: v1.13.14` and `kubernetesVersion: v1.36.5` in [talenv.yaml](../../talos/talenv.yaml) (Renovate-tracked); node configuration uses Talhelper.

**Storage**: Existing RAID format and members require confirmation. The target is a single ZFS media dataset on a two-disk mirror mounted at `/var/mnt/tank` on Talos, plus per-app distributed persistent storage. Longhorn is configured in `kubernetes/workloads/longhorn-system/longhorn/`, but the live StorageClass, schedulability, replica capacity and free space remain unverified.

**Scope**: Approximately 9 TB and the discovered Compose services, including Sonarr, Radarr, Plex and Transmission if present. Inventory may change the service list.

**Constraints**: Confirm stable `/dev/disk/by-id/` identities before every destructive step; stop writers; preserve source until verified; explicit operator approvals; no direct `kubectl apply`; PR + passing CI + Argo CD sync checkpoints before live actions; one dataset for hardlinks; pool-identity guard against missing/wrong mounts; preserve secrets and paths. Downtime and backup/recovery capacity must be agreed before execution.

**Observability**: Surface failures visibly via Argo CD sync/health checks, pod/init-container events and logs (including the pool-identity guard), Prometheus/VictoriaMetrics alerts or health checks for workload crash loops, mount failures, and ZFS pool degradation (e.g., node/exporter check or scheduled pool health job emitting metrics/alerts). Access read-only via cluster observability dashboards or Radar MCP.

**Validation**: `task lint`, `task dev:validate` (or `task dev:validate:ci` when age key is absent), offline render checks, and staged operator-observed acceptance in [quickstart.md](quickstart.md). Live branch testing follows `task dev:start`/`task dev:sync` and always runs `task dev:stop` to restore `main` references.

## Constitution Check

- **GitOps & PR gates**: Permanent node, PVC, and workload configuration belongs in this repository. Staged PRs with at least one passing CI check and Argo CD reconciliation gate live seeding, worker installation, and app startup. No direct `kubectl apply` is used.
- **Modularity & least privilege**: Each app is independently enable/disable-able with documented storage, network, secret, and node dependencies; least-privilege service accounts, network policies, and SOPS/ExternalSecret secret handling. Hardware GPU access is conditional.
- **DRY & Renovate**: Chart versions, image tags, and Talos extension/image references are tracked by Renovate without duplicated pins.
- **Observability & failure transparency**: Health checks, pool-identity guard failures, workload alerts, and ZFS pool degradation signals are explicitly defined and validated.
- **Quality & validation**: Project rendering and lint checks, content/hardlink copy verification, health, negative mount-guard test, and reboot acceptance. Destructive gates require explicit operator decisions.
- **Template reuse**: Parameterize site-specific hardware and storage, document prerequisites. No unexplained hardcoded identity or untracked dependency.
- **Post-design review**: No intentional constitutional exception; implementation is blocked until actual storage, safe ZFS compatibility/import, backup/recovery decision, and observability design have been verified.

## Project Structure

```text
specs/20261218-120000-migrate-media-node/  # specification, design and tasks
 talos/talconfig.yaml                       # existing node inventory and Talhelper config
 talos/patches/                             # node-specific changes as appropriate
 kubernetes/workloads/apps/<app>/           # discovered media applications
 kubernetes/workloads/network/              # access routes where required
 docs/                                      # provisioning and migration runbooks
 README.md                                  # application inventory
```

## Delivery and Dependencies (Staged PR Flow)

1. **Discovery & recovery decision (no cluster changes)**: Read-only discovery identifies the source project, stable disk IDs, applications, live Longhorn capacity, and backup availability. Confirm Ubuntu-created ZFS pool feature compatibility with the pinned Talos ZFS extension (`v1.13.14`). Record recovery limits and operator decision before any destructive step.
2. **PR 1 — Storage PVCs & disabled app scaffolding**: Merge GitOps-managed per-app config PVCs (sized >= 1.5x observed footprint) with app workloads disabled (or `replicas: 0`) so no consumer starts early. Pass CI and wait for Argo CD reconciliation. Stop writers, create and verify cold app backups (demonstrating restore), and seed each PVC using a single-writer seeding procedure (e.g., short-lived seeding Job or helper Pod targeting the bound PVC with writers stopped, verified and removed/disabled afterward).
3. **Storage migration (explicit per-step approvals)**: With separate operator approvals and immediate `/dev/disk/by-id/` checks before each destructive step: detach one RAID member, change controller mode and reboot *if required by discovery*, create a Talos-compatible single-disk ZFS pool and unified dataset with a pool-identity marker file, copy quiesced data in a persistent session, and run metadata/hardlink/checksum verification with zero unexplained diffs. Review backup/recovery limits and obtain point-of-no-return approval before wiping the remaining source disk. Attach source disk, resilver in a persistent session with progress/error monitoring until healthy, then cleanly export the pool.
4. **PR 2 — Talos worker & observability**: Add the worker and its dedicated OS disk (`/dev/disk/by-id/`) to `talos/talconfig.yaml` with a Renovate-tracked compatible ZFS-enabled image URL and required patches under `talos/patches/`. Include ZFS pool/mount health monitoring and alerts. Pass CI, review generated Talos config, obtain explicit OS-disk installation approval, install only to the OS disk, and prove automatic pool import and mount readiness across a reboot before enabling apps. Avoid forced imports unless ownership and recovery risks are investigated and explicitly approved.
5. **PR 3 — Enable media workloads**: Enable inventoried apps one by one (or via per-app toggles) with compatible paths, numeric ownership, worker affinity, single-writer strategy (`Recreate` / `replicas: 1`), secrets, ingress/network policies, conditional GPU access, and the pool-identity guard init container. Pass CI and Argo CD sync, run positive and negative acceptance checks (including missing-pool guard test), update docs, and retain the cold backup for at least seven days.

Pool creation, boot installation, migration seeding and live deployment require implementation-specific operational procedures reviewed against discovered facts; none are authorized by this plan alone. The guide's direct `kubectl apply` and forced-import suggestions are not adopted as default project workflow.
