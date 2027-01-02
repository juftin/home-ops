# Feature Specification: Migrate Ubuntu Media Host to a Talos Worker

**Feature Branch**: Current worktree
**Created**: 2026-12-18
**Status**: Draft
**Input**: Operator request and attached Ubuntu RAID 1 and media stack migration guide.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Preserve data through storage migration (Priority: P1)

As the operator, I need to migrate the existing mirrored media and application state without data loss, with explicit checkpoints before irreversible actions.

**Why this priority**: The original array and Ubuntu installation contain the only known working copies.

**Independent Test**: Inventory the host and run the migration through the verified storage mirror checkpoint, comparing the source and destination and checking that both mirror members are healthy.

**Acceptance Scenarios**:

1. **Given** the running Ubuntu host, **When** discovery is complete, **Then** the operator has recorded disk identities, array membership, storage capacity, application inventory, paths, ownership, and cluster storage availability.
2. **Given** applications have stopped and their state is consistent, **When** state is copied, **Then** every discovered application's configuration is independently verified and a cold fallback copy is retained.
3. **Given** one original disk remains readable, **When** media is copied to the other disk, **Then** a comparison shows no unexplained differences before the original disk is reused.
4. **Given** the copy has passed verification, **When** the operator explicitly approves reuse of the original disk, **Then** the destination becomes a healthy two-disk mirror.

### User Story 2 - Join the machine to the cluster (Priority: P2)

As the operator, I need the former Ubuntu machine to join this project's cluster as a Talos worker and regain access to its media after reboots.

**Why this priority**: The machine must become reliable cluster capacity before workloads can move.

**Independent Test**: Install onto the identified OS disk, confirm the worker is ready and its media is accessible, then reboot and repeat the checks.

**Acceptance Scenarios**:

1. **Given** a verified exported storage pool and explicit installation approval, **When** Talos is installed, **Then** only the dedicated OS disk is selected and the worker joins the existing cluster.
2. **Given** the worker restarts, **When** it becomes ready, **Then** the mirrored media storage is available without manual intervention.

### User Story 3 - Restore the media stack (Priority: P3)

As a media user, I need my existing services, libraries, downloads, metadata and playback to continue working under Kubernetes.

**Why this priority**: Restored user-facing behavior completes the migration.

**Independent Test**: Deploy the inventoried applications from this repository and exercise library access, download integration, seeding, playback, and hardlink creation.

**Acceptance Scenarios**:

1. **Given** verified application state and media storage, **When** the workloads start, **Then** each application sees its existing configuration and media at compatible paths.
2. **Given** a download and media library on the shared filesystem, **When** a file is hardlinked between them, **Then** both names reference the same file.
3. **Given** the restored stack, **When** a user checks libraries, download clients and playback, **Then** existing state and integrations work without missing files or data errors.

### Edge Cases

- Disk identities or array membership differ from the guide: stop and reconcile the inventory before changing disks.
- Source capacity exceeds available destination capacity, or no independent backup exists: stop and document the recovery risk before proceeding.
- The copy, comparison, resilver, pool import, or application-state verification fails: preserve remaining source data and stop before the next destructive step.
- A reboot changes device names or prevents array assembly: identify disks by stable hardware identity and verify readability before proceeding.
- The worker is unavailable or the storage pool is missing: workloads must not silently start against an empty directory or a different node.
- Hardware transcoding is unavailable or not used: retain software playback; verify hardware transcoding only when required by discovery.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The migration MUST begin with read-only discovery of OS and data disks by stable `/dev/disk/by-id/` identity and serial number, RAID layout, mounts, exact byte-level capacity (verifying ZFS headroom for ~9 TB plus any backup stored on the pool), BIOS SATA controller impact on the OS boot SSD, Compose applications, configuration paths, numeric ownership (`PUID`/`PGID`), service names, media paths, GPU transcoding usage, and existing cluster storage. A complete variable manifest MUST be recorded before any state change.
- **FR-002**: The operator MUST explicitly approve removal of a RAID member, the controller-mode change and reboot (whenever discovery establishes that a change is required), each data-disk wipe, and installation of Talos to the OS disk before those actions occur. The original data disk wipe is a separate point-of-no-return approval.
- **FR-003**: The migration MUST verify the identity and role of the target disk by both `/dev/disk/by-id/` path and hardware serial number immediately before each destructive operation; the Talos installation target MUST be the dedicated OS disk, never either media disk. Pool creation MUST NOT blindly pass `-f` over unrecognized signatures—confirm zero signatures via `wipefs` on the verified destination disk first.
- **FR-004**: All Compose applications and other writers (including cron, SMB/NFS, or host backup jobs holding open handles on the media mount) MUST be stopped and verified stopped before copying application databases or the final media copy. Application state MUST include all discovered services and preserve numeric UIDs/GIDs, permissions, timestamps, xattrs, ACLs, and links.
- **FR-005**: Each application MUST receive persistent configuration storage sized at least 1.5 times its discovered configuration footprint, subject to available capacity, and its copied state MUST be verified before source storage is altered.
- **FR-006**: The original media array MUST remain readable until the destination copy has passed a verified comparison with zero unexplained differences: a dry-run metadata/attribute diff (`--numeric-ids --itemize-changes` preserving ownership, permissions, timestamps, xattrs, ACLs, and hardlinks), content-integrity verification (full checksum pass or documented operator-approved sampling strategy for the dataset size), and hardlink topology verification (matching inode/link-count relationships). Expected filesystem-level metadata differences MUST be explicitly classified and resolved before source destruction.
- **FR-007**: Media and downloads MUST reside on one ZFS dataset (`tank/data`) on a two-disk mirror, preserving hardlinks and the existing directory structure. The pool MUST be mounted under `/var/mnt/tank` on Talos (never `/tank`, as Talos root is read-only) and created with feature flags verified compatible with the pinned Talos `siderolabs/zfs` extension (`feature@*` recorded before wiping the source disk).
- **FR-008**: Long-running copy and mirror recovery operations MUST survive the operator's interactive session disconnecting and expose progress and errors.
- **FR-009**: The pool MUST be healthy on both identified disks, exported cleanly before operating-system migration, and available automatically after worker startup and reboot.
- **FR-010**: The worker's configuration and all permanent cluster resources MUST be managed through this repository's established GitOps workflow; cluster-state changes MUST go through a pull request with at least one passing CI check and Argo CD reconciliation checkpoint before dependent live actions proceed. No direct `kubectl apply` is used to test or establish desired state. Each migrated application MUST expose an independent enable/disable toggle and document its dependencies, and chart/image/extension versions MUST be tracked by Renovate.
- **FR-011**: Each restored application MUST use its own persistent configuration, compatible numeric ownership and existing media paths and service identities, with required network access and secrets handled according to project conventions. Media-dependent workloads MUST include a pool-identity guard (verifying the mountpoint is the expected ZFS dataset via filesystem/device check and a marker file, failing fast with clear logs/events if absent or wrong) so workloads never start against an empty host directory or wrong pool.
- **FR-012**: Applications using single-writer configuration storage or SQLite MUST run one replica with non-overlapping replacement, and media-dependent workloads MUST be restricted to the storage-bearing worker unless an explicitly designed shared-storage alternative is adopted.
- **FR-013**: The restored stack MUST support existing library access, download-client communication, torrent state and playback; hardware transcoding MUST be retained and verified if it was in use and required.
- **FR-014**: The migration MUST retain a verified cold configuration and Compose backup for at least seven days of stable operation; removal is optional and requires operator judgment. At least one copy of the cold config backup MUST reside outside the single-disk intermediate `tank` pool (e.g., on seeded distributed PVCs and/or off-host storage) so a single destination-disk failure cannot lose both media and app state. When an independent media backup exists, restore capability MUST be demonstrated before destructive storage changes; when no independent media backup exists, the operator MUST record explicit risk acceptance and still demonstrate cold application-config backup restore before any destructive step. A recovery procedure MUST describe the remaining recovery options at each destructive checkpoint.
- **FR-015**: Documentation MUST capture prerequisites, inventory, checkpoints, recovery limits, verification, observability/alerting signals (workload health, Argo CD sync/health, ZFS pool degradation, and mount failure), and any necessary manual steps without storing secrets in plaintext.

### Key Entities

- **Source host and disks**: Ubuntu OS disk and two identified RAID members, each with a verified role and hardware identity.
- **Media dataset**: Existing media and download files, metadata and hardlink relationships migrated to the mirrored destination.
- **Application state**: Per-service configuration, databases and metadata, with a verified cold backup and persistent destination.
- **Worker and workloads**: The cluster node, its mounted storage, and the migrated applications managed by this project.

### Assumptions and Scope

- The attached guide describes the intended starting point; discovery must establish actual hardware, array format, services and capacity before a plan is executed.
- The existing cluster has suitable distributed storage and sufficient capacity; this must be verified rather than assumed.
- The guide's single-disk intermediate stage has no disk redundancy. A mirror is not a backup; an independent verified backup is strongly preferred and recovery limitations must be explicit before approvals.
- Multi-node media access via NFS is a future option, not required for this migration. No execution or live cluster changes are authorized by this specification.
- Estimates in the guide for copy and resilver duration are planning estimates, not acceptance thresholds.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of discovered applications have verified configuration copies and an inventoried cold backup before destructive storage changes.
- **SC-002**: The final source-to-destination comparison reports zero unexplained file or metadata differences before the source disk is wiped, and both mirror members finish healthy with zero reported errors.
- **SC-003**: The worker rejoins and all migrated media is accessible after at least one reboot without manual pool import.
- **SC-004**: All migrated applications start without crash loops, all configuration volumes are bound, and a test hardlink shares one inode across download and media paths.
- **SC-005**: Existing libraries, a download-client connection, torrent seeding and media playback each pass an operator-observed end-to-end check; hardware transcoding passes when required.
- **SC-006**: Every destructive approval and verification checkpoint is recorded, and the cold backup remains available for at least seven days of stable operation.
