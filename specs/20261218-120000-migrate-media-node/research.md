# Research and Decisions

## Repository integration

**Decision**: Use existing Talhelper node configuration, pinned Talos version, Argo CD app structure and project validation workflow. **Rationale**: These are the repository's source of truth. **Alternative**: standalone machine and raw cluster manifests, rejected because they bypass established management.

## Application storage

**Decision**: Assess existing Longhorn configuration and live capacity before selecting distributed per-app PVCs. **Rationale**: The repository contains Longhorn but does not establish live capacity or class suitability. **Alternative**: assume the PDF's NVMe StorageClass exists, rejected without evidence.

## Bulk data and recovery

**Decision**: A single mirrored ZFS dataset retains hardlinks; use a checked, quiesced copy, verify before source destruction, and retain a separately verified backup whenever feasible. **Rationale**: Different filesystems cannot share hardlinks, and the intermediate single-disk stage is vulnerable to loss. **Alternative**: NFS-backed multi-node access is deferred; a mirror alone is not backup.

## Outstanding discovery gates

The host's controller and array behavior, backup capacity, actual service inventory, disk identities, compatible pool feature set, extension/image availability for the pinned Talos version, automatic import behavior, and GPU requirements must be established before execution. The guide's commands are examples, not evidence that these are safe for this host. Plan pool feature compatibility and recovery before any destructive operation; do not blindly force-import a pool that may be active elsewhere.

## Talos ZFS extension

**Decision**: Select the extension compatible with the pinned Talos release and verify import and reboot on the selected version before depending on it. The [Sidero extensions documentation](https://github.com/siderolabs/extensions/blob/main/README.md) describes startup pool import; [Talos maintainers](https://github.com/siderolabs/talos/discussions/12960) note ZFS is not a native Talos volume type. A [reported shutdown issue involving zvols](https://github.com/siderolabs/extensions/issues/1174) warrants checking relevance to the chosen version. These sources do not establish that this particular host or pool configuration is compatible.
