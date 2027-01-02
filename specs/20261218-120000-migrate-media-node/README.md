# Ubuntu RAID 1 → Talos ZFS Worker Migration Guide

Agent entrypoint for migrating the Ubuntu Server + Docker Compose media host (`juftin/homelab`) into a Talos Linux Kubernetes worker node with a 2-disk ZFS mirror and **zero data loss**.

> **Important:** [source-guide.md](source-guide.md) is a verbatim extraction of the original PDF kept for reference **only**. It contains unsafe or outdated commands (`kubectl apply`, blind `zpool create -f`, `zpool import -f`, cold backup stored only on the single-disk pool, weak `rsync` check, and an incomplete variable table). Where anything conflicts, **`spec.md`, `plan.md`, `tasks.md`, and `AGENTS.md` always win.**

## Reading Order

1. [spec.md](spec.md) — requirements, safety invariants, HITL approval gates, and success criteria
2. [plan.md](plan.md) — staged PR architecture, observability, and dependency flow
3. [tasks.md](tasks.md) — ordered execution checklist (`T001`–`T027`, plus PR/CI gates `T009a`, `T017a`, `T017b`, `T023a`)
4. [data-model.md](data-model.md) — required Phase 0 variable manifest and entity states
5. [quickstart.md](quickstart.md) — verification and acceptance checks (including negative mount-guard test)
6. [research.md](research.md) — Talos ZFS extension notes and open verification items
7. [source-guide.md](source-guide.md) — reference-only extraction of the original PDF

## Repo Pointers

- Talos & Kubernetes version pins: `talos/talenv.yaml` (Renovate-tracked)
- Node inventory & worker config: `talos/talconfig.yaml` and `talos/patches/`
- Distributed storage (Longhorn): `kubernetes/workloads/longhorn-system/`
- Observability & alerts: `kubernetes/workloads/observability/`
- App manifests: `kubernetes/workloads/apps/`
- Ingress / auth / network: `kubernetes/workloads/network/`, `kubernetes/workloads/auth/`

## Decisions Required Before PR 1

Resolve and record these in `docs/media-migration.md` during Phase 0:

- **Namespace convention:** `AGENTS.md` uses one namespace per app under `kubernetes/workloads/apps/<app-name>/`, whereas the original guide uses a single `media` namespace so short Compose DNS names (e.g., `http://transmission:9091`) keep working unchanged. Confirm which convention to use before writing manifests; if using per-app namespaces, update inter-app URLs to FQDNs (e.g., `http://transmission.transmission.svc.cluster.local:9091`).
- **Source repository path/URL:** Confirm the exact location of `juftin/homelab` Compose files (`<COMPOSE_DIR>`).
- **Access & auth model:** Decide per app whether access is LAN-only, Tailscale, or SSO-protected (per `docs/APP-ACCESS.md`).
- **ZFS ARC cap (`zfs_arc_max`):** Pick a cap based on actual host RAM so Kubernetes workloads and Longhorn are not starved.
- **Independent media backup:** Confirm whether an off-host media backup exists; if not, record explicit risk acceptance and verify cold app-config restore before any destructive step.

## Phase 0: Read-Only Discovery Commands

Run these read-only checks to populate every variable in [data-model.md](data-model.md) before modifying any state. **Do not commit secret values.**

```bash
# --- On the Ubuntu host (read-only) ---
lsblk -o NAME,SERIAL,SIZE,FSTYPE,TYPE,MOUNTPOINT,MODEL
ls -l /dev/disk/by-id/
free -h
cat /proc/mdstat
sudo mdadm --detail --scan
df -B1 / <RAID_MOUNT>
sudo fuser -vm <RAID_MOUNT> || true

# Check SATA controller mode and whether OS boot SSD shares the controller
lspci -nnk | grep -iA3 -E 'sata|raid|nvme|ahci'
lsblk -no NAME,TRAN,TYPE,MOUNTPOINT

# Check OpenZFS availability/version on Ubuntu (if installed)
zfs version 2>/dev/null || echo "zfsutils-linux not installed yet"

# Inspect Docker Compose stack and /config footprint
cd <COMPOSE_DIR>
docker compose ps
docker compose config > ~/compose-resolved.yaml
grep -E 'PUID|PGID|TZ|volumes|devices|image' ~/compose-resolved.yaml
sudo du -sh /path/to/host/<app>...

# --- On the Kubernetes management workstation (read-only) ---
kubectl --kubeconfig kubeconfig get nodes -o wide
kubectl --kubeconfig kubeconfig get storageclass
kubectl --kubeconfig kubeconfig get pods -n longhorn-system
```

## Rollback Matrix

| Checkpoint | Intact Copies | Rollback Path | Point of No Return? |
| --- | --- | --- | --- |
| After Phase 0 discovery | Everything untouched | No rollback needed | No |
| After `docker compose down` & PVC seeding (`T010`) | Original OS SSD `/config`, cold backup outside `tank`, RAID 1 intact | Restart Compose stack (`docker compose up -d`) | No |
| After `mdadm --fail/--remove` Disk B (`T011`) | Degraded RAID 1 on Disk A + OS SSD | Re-add Disk B to mdadm array and let it resync | No |
| After BIOS RAID → AHCI switch (`T012`) | Degraded RAID 1 on Disk A + OS SSD (verify boot!) | Switch BIOS back to RAID/RST if OS fails to boot | No |
| After wiping Disk B & creating single-disk `tank` (`T013`) | Degraded RAID 1 on Disk A + OS SSD | Destroy `tank`, re-add Disk B to mdadm array | No |
| After `rsync` + verification (`T014`) | Degraded RAID 1 on Disk A + verified copy on Disk B | Keep Disk A; re-run copy or revert to mdadm | No |
| **After wiping Disk A (`T015`)** | **Verified copy on Disk B ONLY (no redundancy until resilver finishes)** | **Cannot revert to legacy RAID 1** | **YES — Disk A wipe** |
| After `zpool attach` resilver (`T016`) | Healthy 2-disk ZFS mirror `tank` + OS SSD | Export `tank`; keep Ubuntu OS SSD intact until Talos install | No (for data) |
| **After `talosctl apply-config` (`T019`)** | **Exported 2-disk ZFS mirror `tank` + seeded PVCs + off-host cold config backup** | **Ubuntu OS SSD is wiped; reinstall Ubuntu or fix Talos config while leaving both HDDs untouched** | **YES — OS SSD** |
| After enabling Kubernetes workloads (`T021`–`T024`) | 2-disk ZFS mirror `tank` + PVCs + cold backup (retained ≥ 7 days) | Disable/scale down app toggles via GitOps PR; restore app config from cold backup | No |
