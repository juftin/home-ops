# Migration Data Model

## Required Variable Manifest (complete during Phase 0 discovery)

| Variable | Purpose | Source / Constraint |
|----------|---------|---------------------|
| `OS_BOOT_DISK` | Dedicated SSD holding Ubuntu `/` (Talos `install.disk`) | `/dev/disk/by-id/...` — never either media HDD |
| `DISK_A_BY_ID`, `SERIAL_A` | Primary source RAID member kept readable until final approval | Verified by hardware serial before every destructive step |
| `DISK_B_BY_ID`, `SERIAL_B` | Detached RAID member formatted first as single-disk `tank` | Verified by hardware serial before every destructive step |
| `RAID_DEVICE`, `RAID_MOUNT` | Active mdadm/FakeRAID device and mountpoint | Exact byte usage via `df -B1` |
| `NVME_STORAGE_CLASS` | Verified live distributed StorageClass | Capacity checked for >= 1.5x per-app config footprint |
| `APP_LIST` | Discovered Docker Compose services | Exact names preserved for ClusterIP Services |
| `CONTAINER_DATA_PATH` | In-container media/downloads path | Unchanged from Compose so DBs/torrents match |
| `PUID`, `PGID`, `TZ` | Numeric ownership and timezone | Verified against existing `/config` and media files |
| `TALOS_NODE_NAME`, `TALOS_NODE_IP` | Target Kubernetes worker name and static IP | Added to `talos/talconfig.yaml` |
| `INTEL_GPU_TRANSCODE` | Whether QuickSync hardware transcoding is in use | Conditional `i915` / `intel-ucode` extensions |
| `SCHEMATIC_ID`, `TALOS_VERSION` | Talos Image Factory schematic & pinned version | Matched to `talos/talenv.yaml` (Renovate-tracked) |

## Core Entities

- **Inventory**: host, OS disk and both media disk stable IDs and serials; array members, mount, filesystem, exact byte usage, free destination and backup capacity, and SATA/BIOS controller impact on OS boot SSD. Every role is verified before destructive operations.
- **Application record**: Compose service, image, configuration source, size, ownership, data paths, service dependencies, credentials reference, and optional GPU need. Each discovered service has a verified consistent copy and a persistent destination of at least 1.5 times observed footprint.
- **Migration checkpoint**: action, operator approval where required, disk identities, time, verification evidence and available recovery path. No secret contents are recorded.
- **Media pool**: one dataset containing downloads and media, two verified members after resilver, Talos-compatible features and mountpoint. State transitions: source intact → one source member retained and destination copy → comparison passed → operator approves source destruction → mirror healthy → exported → imported and reboot verified.
- **Workload**: one replica with non-overlapping replacement for each single-writer config; assigned to the media worker where local storage is needed. Startup depends on verified media mount availability.
