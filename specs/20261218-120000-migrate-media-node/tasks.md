# Tasks: Migrate Ubuntu Media Host to a Talos Worker

**Input**: [spec.md](spec.md), [plan.md](plan.md), [research.md](research.md), [data-model.md](data-model.md), [quickstart.md](quickstart.md)

All execution tasks involving the host or cluster require operator coordination. Record approvals separately; this task list does not authorize destructive actions. Never include secret contents in records.

## Phase 1: Setup

- [ ] T001 Review source Compose configuration from juftin/homelab and record non-secret inventory and unknowns in `docs/media-migration.md`.
- [ ] T002 Record current repository, Talos, application and cluster constraints in `docs/media-migration.md`, including a maintenance window and recovery contacts.

## Phase 2: Foundational prerequisites

- [ ] T003 Inventory OS disk and RAID members by serial and stable `/dev/disk/by-id/`, array type, filesystem, mount, exact byte-level capacity (checking usable TiB and ZFS headroom against ~9 TB plus any on-pool backup), and SATA/controller-mode impact on the OS boot SSD in `docs/media-migration.md`.
- [ ] T004 Inventory each service, configuration size and ownership, paths, dependencies, secrets references and optional GPU needs in `docs/media-migration.md`.
- [ ] T005 Verify live distributed StorageClass availability, topology, replication and free capacity for 1.5 times each app footprint in `docs/media-migration.md`.
- [ ] T006 Determine independent media backup availability and record the operator decision in `docs/media-migration.md`: if an independent media backup exists, verify restore capability before any destructive action; if none exists, explicitly record risk acceptance and verify cold application-config backup restore instead.
- [ ] T007 Verify selected Talos `siderolabs/zfs` extension version, OpenZFS version/feature-flag compatibility (recording planned `compatibility` or `feature@*` constraints), import behavior, and controller-mode/boot-order recovery approach in `docs/media-migration.md`.

## Phase 3: User Story 1 — Preserve data (P1)

**Independent test**: Verify every cold app copy and a zero-difference media comparison; inspect the completed two-disk mirror.

- [ ] T008 [US1] Document exact source-specific stop, backup, restore verification and rollback procedures in `docs/media-migration.md`.
- [ ] T009 [US1] Prepare PR 1 with GitOps-managed per-app configuration PVCs based on discovery under `kubernetes/workloads/apps/` (minimum 1.5x observed footprint) and keep consuming workloads disabled (or `replicas: 0`) via explicit per-app toggles so no consumer starts before seeding. Document the single-writer seeding workflow (e.g., temporary seeding Pod/Job removed after verification) in `docs/media-migration.md`.
- [ ] T009a [US1] **PR/CI Gate 1**: Open PR 1, run `task lint` and `task dev:validate:ci`, obtain at least one passing CI check, merge, and confirm Argo CD reconciles the PVCs cleanly with zero running app consumers; record PR/sync evidence in `docs/media-migration.md`.
- [ ] T010 [US1] Stop all app and media writers; confirm none remain, create and verify cold app backups (including a test restore), and seed and verify each PVC using the approved single-writer procedure with no concurrent writers in `docs/media-migration.md`.
- [ ] T011 [US1] Re-verify target disk `/dev/disk/by-id/` identity and role immediately before action; obtain and record explicit approval before detaching the identified RAID member; verify degraded source readability in `docs/media-migration.md`.
- [ ] T012 [US1] If discovery establishes that a controller-mode change is required, obtain separate explicit approval before changing it and rebooting; immediately re-identify both disks by `/dev/disk/by-id/` and verify source readability in `docs/media-migration.md`.
- [ ] T013 [US1] Re-verify destination disk `/dev/disk/by-id/` identity and serial; obtain approval to wipe only the destination disk and confirm zero remaining signatures via `wipefs`; create a Talos-compatible single-disk ZFS pool (without blindly passing `-f`) and unified `tank/data` dataset with a pool-identity marker file; record `zpool get all tank | grep feature@` evidence in `docs/media-migration.md`.
- [ ] T014 [US1] Copy quiesced media with metadata and hardlinks using a persistent session; store a cold config backup copy outside the single-disk `tank` pool as well; verify zero unexplained differences via dry-run metadata/attribute diff (`--numeric-ids --itemize-changes`), content-integrity verification (full checksum pass or approved sampling strategy), and hardlink inode/link-count topology check; classify any expected filesystem metadata diffs and record results in `docs/media-migration.md`.
- [ ] T015 [US1] Re-verify source disk `/dev/disk/by-id/` identity and role; review verified copy, independent backup and recovery limits; obtain separate point-of-no-return approval before wiping the source disk in `docs/media-migration.md`.
- [ ] T016 [US1] Add the source disk to the mirror and monitor resilver to completion inside a persistent session (surviving disconnects) with recorded progress, checksum, and error output; verify both members are healthy and cleanly export the pool in `docs/media-migration.md`.

## Phase 4: User Story 2 — Join the worker (P2)

**Independent test**: Confirm the worker is Ready and media is available, then reboot and repeat without manual import.

- [ ] T017 [US2] Prepare PR 2 adding the discovered worker and its dedicated OS disk (`/dev/disk/by-id/`) to `talos/talconfig.yaml`, with a Renovate-tracked compatible version-pinned ZFS-enabled image URL and required node patches under `talos/patches/`.
- [ ] T017a [US2] Define observable health signals and alerts (Prometheus/VictoriaMetrics rules or health checks) for ZFS pool degradation, missing/unmounted `/var/mnt/tank`, Argo CD sync/health failures, and workload crash loops, plus their read-only access path (e.g., Grafana/Radar MCP).
- [ ] T017b [US2] **PR/CI Gate 2**: Open PR 2, pass `task lint` and `task dev:validate:ci`, merge, and verify Argo CD reconciles monitoring/alerting resources before installing the worker; record PR/sync evidence in `docs/media-migration.md`.
- [ ] T018 [US2] Document reviewed installation and storage-import recovery steps, including explicit OS-disk installation approval, in `docs/media-migration.md`.
- [ ] T019 [US2] Validate generated worker configuration, re-verify target OS disk `/dev/disk/by-id/` identity (confirming it is neither media disk), obtain explicit installation approval and install only to the OS disk; record readiness in `docs/media-migration.md`.
- [ ] T020 [US2] Verify ZFS extension, pool identity marker, `/var/mnt/tank` mount, observability signals, and data; reboot with operator coordination and verify automatic import and worker readiness in `docs/media-migration.md`.

## Phase 5: User Story 3 — Restore media services (P3)

**Independent test**: Verify each inventoried service, hardlinks, download integrations and playback using `quickstart.md`.

- [ ] T021 [US3] Prepare PR 3 creating manifests for each discovered service in `kubernetes/workloads/apps/`, with independent enable/disable toggles, documented dependencies (storage, network, secrets, node affinity), Renovate-tracked chart/image versions, dedicated config PVCs, one replica, and non-overlapping replacement (`Recreate`) where required.
- [ ] T022 [US3] Configure compatible media paths, numeric ownership, service identities, worker affinity, and a concrete pool-identity guard (init container verifying `/var/mnt/tank` mount/filesystem type and the pool-identity marker file, failing fast with clear logs/events) under `kubernetes/workloads/apps/`.
- [ ] T023 [US3] Configure required secrets (SOPS/ExternalSecret), ingress, network policies and conditional GPU access under `kubernetes/workloads/apps/` and `kubernetes/workloads/network/` following repository patterns; review rendered manifests for version pins and policy scope.
- [ ] T023a [US3] **PR/CI Gate 3**: Open PR 3, pass `task lint` and `task dev:validate:ci`, merge, and confirm Argo CD reconciles enabled apps cleanly; record PR/sync evidence in `docs/media-migration.md`.
- [ ] T024 [US3] Validate hardlinks, libraries, download client, seeding, playback, conditional hardware transcoding, pool-degradation/mount-failure alerts, and a **negative mount-guard test** (confirming workloads refuse to start and expose failure when the pool marker or mount is absent); record evidence in `docs/media-migration.md`.

## Phase 6: Cross-cutting validation

- [ ] T025 Update `README.md` and `docs/ARCHITECTURE.md` for the final apps, storage and node dependencies.
- [ ] T026 Run `task lint`, `task dev:validate` and applicable CI rendering checks; document outcomes and restore Argo CD refs after any branch test in `docs/media-migration.md`.
- [ ] T027 Retain and verify access to the cold backup for at least seven days of stable operation, then record the operator's retention decision in `docs/media-migration.md`.

## Dependencies and execution strategy

Setup and discovery block all migration execution. US1 precedes US2 because the pool must be verified and exported before the OS migration; US2 precedes US3 deployment because the worker and mount must be proven. The MVP is US1's verified storage migration, with its explicit loss-of-redundancy and recovery limitations. Documentation and manifest drafting may proceed concurrently after discovery when they touch separate files, but live storage and approval gates are strictly sequential. App-specific manifest work can be parallelized only after the inventory and shared volume decisions are complete.
