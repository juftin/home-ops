# Source Guide: Ubuntu RAID 1 and Media Stack Migration

This is a page-by-page text extraction of the supplied PDF, preserved as reference for a future migration agent. Extraction may lose table layout or symbols; consult the original PDF when details are unclear. Examples are not verified against this host. The spec and project instructions govern: do not run direct `kubectl apply`, assume disk identities, force-import pools, or execute destructive steps without required approvals. The source contains literal `None` artifacts and an incomplete variable table; do not infer missing values.

## Source page 1

```text
Agent Implementation Guide: Ubuntu RAID 
1 & Media Stack Migration to Talos ZFS and 
Kubernetes 
1. Objective & Target Architecture 
This document is an executable specification for an AI infrastructure agent and human operator to 
migrate an existing Ubuntu Server into a Talos Linux Kubernetes worker node with zero data loss 
across ~9 TB of media and Docker Compose application state. 
Source State 
●​
Host OS: Ubuntu Server on a dedicated OS boot SSD. 
●​
Bulk Storage: Two 10 TB HDDs configured in BIOS software RAID 1 ("FakeRAID" / Intel RST / 
IMSM), ~9 TB utilized. 
●​
Workloads: Docker Compose media stack (including Sonarr, Radarr, Plex, Transmission, 
and companion apps) with host bind-mounted /config directories and bulk media/
download mounts. 
●​
Existing Cluster: An active Kubernetes cluster with a distributed NVMe StorageClass 
already available. 
Target State 
Storage Tier 
Backing Infrastructure 
Kubernetes Mechanism 
Mounted Path 
Contents & Tuning 
App Config & Databases 
Distributed NVMe Storage 
(StorageClass) 
PersistentVolumeClaim 
(ReadWriteOnce) 
/config 
SQLite DBs (sonarr.db, 
radarr.db, Plex DB), metadata, 
thumbnails, .resume files; low-
latency IOPS and cross-node 
replication 
Bulk Media & Torrents 
Local 2x 10 TB HDD ZFS Mirror 
(tank) 
hostPath (Directory) pinned 
via nodeSelector (or optional in-
cluster NFS RWX) 
/var/mnt/tank/data -> 
container /data 
Single unified dataset tank/data 
(recordsize=1M, 
compression=lz4, atime=off) 
holding both torrents/ and 
media/ so atomic hardlinks work
```

## Source page 2

```text
Storage Tier 
Backing Infrastructure 
Kubernetes Mechanism 
Mounted Path 
Contents & Tuning 
Host OS 
Dedicated OS Boot SSD 
Talos Linux Worker Node 
Read-only / + /var 
Custom Talos Image Factory 
image with siderolabs/zfs 
(plus siderolabs/i915 & 
siderolabs/intel-ucode if 
Intel QuickSync is used) 
2. Agent Operating Protocol & Hard Safety Invariants 
Human-in-the-Loop (HITL) Approval Gates 
The implementing agent MUST pause and obtain explicit operator confirmation before executing 
any of the following actions: 
 
1.​ Failing or removing a disk from the RAID 1 array (mdadm --fail ... --remove ...). 
2.​ Rebooting the host into BIOS/UEFI to switch the SATA controller from RAID / Intel RST to 
AHCI (physical/BIOS step performed by operator). 
3.​ Erasing partition tables or FakeRAID superblocks (wipefs -a, sgdisk --zap-all) on 
Disk B, and especially on Disk A (the point of no return for the legacy RAID). 
4.​ Applying the Talos worker configuration (talosctl apply-config), which wipes the 
Ubuntu OS SSD completely. 
Non-Negotiable Safety Invariants 
1.​ Protect the 10 TB HDDs during Talos install: machine.install.disk MUST target the OS 
boot SSD only. Never point install.disk at either 10 TB HDD. 
2.​ Never copy live SQLite databases: Always run docker compose down and confirm zero 
running containers before seeding PVCs or backing up /config directories so WAL/SHM 
journals flush cleanly. 
3.​ Preserve hardlinks with a single ZFS dataset: Keep torrents/ and media/ inside ONE 
ZFS dataset (tank/data). Never split them into separate datasets, which breaks atomic 
hardlinks across filesystem boundaries. 
4.​ Talos read-only root mountpoint: Set ZFS pool mountpoint to /var/mnt/tank (never /
tank). Talos Linux uses a read-only root filesystem (/). 
5.​ Always address disks by /dev/disk/by-id/: Device letters (/dev/sda, /dev/sdb) can 
shift after switching SATA mode from RAID to AHCI. Verify by hardware serial number 
before every destructive command.
```

## Source page 3

```text
None‎
6.​ Prevent RWO deadlocks and DB corruption: Every Kubernetes media Deployment 
mounting an RWO NVMe PVC or SQLite database MUST use strategy.type: Recreate 
and replicas: 1. 
7.​ Run multi-hour jobs inside tmux: The 9 TB rsync copy (~12–18 hours) and ZFS mirror 
resilver (~10–15 hours) must run inside persistent tmux sessions. 
3. Phase 0: Discovery & Variable Manifest 
Before modifying any state, run read-only discovery commands and populate every variable in the 
manifest table below. 
Discovery Commands (Read-Only) 
# On Ubuntu host 
lsblk -o NAME,SERIAL,SIZE,FSTYPE,TYPE,MOUNTPOINT,MODEL 
cat /proc/mdstat 
sudo mdadm --detail --scan 
ls -l /dev/disk/by-id/ 
 
# Audit Docker Compose config and /config footprint 
cd <COMPOSE_DIR> 
docker compose config > ~/compose-resolved.yaml 
grep -E "PUID|PGID|volumes|devices|image" ~/compose-resolved.yaml 
sudo du -sh /path/to/host/{sonarr,radarr,plex,transmission} 
 
# On Kubernetes management workstation 
kubectl get storageclass 
kubectl get nodes -o wide 
Variable Manifest Table 
Variable 
Description 
Example / Notes 
OS_BOOT_DISK 
Separate SSD holding Ubuntu / 
(target for Talos install) 
/dev/nvme0n1 
RAID_DEVICE 
Active mdadm RAID 1 device 
/dev/md126 
RAID_MOUNT 
Current mountpoint of the 9 TB 
RAID filesystem 
/mnt/raid
```

## Source page 4

```text
None‎
None‎
Step 1.1: Stop the Compose Stack 
cd <COMPOSE_DIR> 
docker compose down 
docker compose ps 
 
Verification Gate: docker compose ps returns zero running containers. 
Step 1.2: Provision ReadWriteOnce NVMe PVCs 
Create the media namespace and one ReadWriteOnce PVC per app, sizing each request at least 
1.5x the du -sh output from Phase 0 (Plex metadata caches often need 20Gi–100Gi+): 
 
apiVersion: v1 
kind: Namespace 
metadata: 
  name: media 
--- 
apiVersion: v1 
kind: PersistentVolumeClaim 
metadata: 
  name: sonarr-config 
  namespace: media 
spec: 
  accessModes: ["ReadWriteOnce"] 
  storageClassName: <NVME_STORAGE_CLASS> 
  resources: 
    requests: 
      storage: 5Gi 
--- 
apiVersion: v1 
kind: PersistentVolumeClaim 
metadata: 
  name: radarr-config 
  namespace: media 
spec: 
  accessModes: ["ReadWriteOnce"] 
  storageClassName: <NVME_STORAGE_CLASS> 
  resources:
```

## Source page 5

```text
None‎
    requests: 
      storage: 5Gi 
--- 
apiVersion: v1 
kind: PersistentVolumeClaim 
metadata: 
  name: plex-config 
  namespace: media 
spec: 
  accessModes: ["ReadWriteOnce"] 
  storageClassName: <NVME_STORAGE_CLASS> 
  resources: 
    requests: 
      storage: 50Gi 
--- 
apiVersion: v1 
kind: PersistentVolumeClaim 
metadata: 
  name: transmission-config 
  namespace: media 
spec: 
  accessModes: ["ReadWriteOnce"] 
  storageClassName: <NVME_STORAGE_CLASS> 
  resources: 
    requests: 
      storage: 2Gi 
 
(Add matching PVCs for any additional services discovered in APP_LIST.) 
 
kubectl apply -f media-pvcs.yaml 
kubectl -n media get pvc 
Step 1.3: Stream Stopped /config Directories into NVMe PVCs 
For each app, stream a tar archive from the Ubuntu host directly into an ephemeral seeding pod 
to preserve numeric UIDs/GIDs, permissions, timestamps, and symlinks:
```

## Source page 6

```text
None‎
None‎
# Repeat for every app in APP_LIST (sonarr, radarr, plex, transmission, etc.) 
sudo tar -cpf - -C /path/to/host/<app> . | \ 
  kubectl -n media run pvc-seed-<app> --rm -i --restart=Never \ 
    --image=alpine:3.20 \ 
    --overrides='{ 
      "spec": { 
        "containers": [{ 
          "name": "seed", 
          "image": "alpine:3.20", 
          "command": ["tar", "-xpf", "-", "-C", "/target"], 
          "stdin": true, 
          "volumeMounts": [{"name": "vol", "mountPath": "/target"}] 
        }], 
        "volumes": [{"name": "vol", "persistentVolumeClaim": {"claimName": "<app>-
config"}}] 
      } 
    }' 
Step 1.4: Verification Gate (NVMe PVC Integrity) 
For every seeded PVC, inspect the volume contents, numeric ownership, and size: 
 
kubectl -n media run pvc-verify-<app> --rm -i --restart=Never \ 
  --image=alpine:3.20 \ 
  --overrides='{ 
    "spec": { 
      "containers": [{ 
        "name": "verify", 
        "image": "alpine:3.20", 
        "command": ["sh", "-c", "ls -ln /target && du -sh /target"], 
        "volumeMounts": [{"name": "vol", "mountPath": "/target"}] 
      }], 
      "volumes": [{"name": "vol", "persistentVolumeClaim": {"claimName": "<app>-
config"}}] 
    } 
  }' 
 
Pass Criteria: Expected database/config files exist, numeric UID/GID matches PUID/PGID, and 
PVC du -sh matches source du -sh.
```

## Source page 7

```text
None‎
None‎
None‎
5. Phase 2: Degrade RAID 1 & Switch BIOS SATA Mode to AHCI 
Step 2.1: Confirm Zero Open File Handles on ${RAID_MOUNT} 
sudo fuser -vm <RAID_MOUNT> 
 
Stop any remaining background services (NFS/SMB/cron jobs) holding files open. 
Step 2.2: [HITL Gate] Fail and Remove Disk B 
sudo mdadm <RAID_DEVICE> --fail /dev/<DISK_B_DEV> --remove /dev/<DISK_B_DEV> 
cat /proc/mdstat 
 
Verification Gate: cat /proc/mdstat reports [2/1] [U_] with Disk A active. 
Step 2.3: [HITL Gate — Operator Action] Switch BIOS from RAID to AHCI 
Reboot the machine into BIOS/UEFI, change the SATA controller mode from RAID / Intel RST to 
AHCI, save settings, and boot back into Ubuntu. 
Step 2.4: Verification Gate (Post-AHCI Re-Identification) 
lsblk -o NAME,SERIAL,SIZE,FSTYPE,MOUNTPOINT 
cat /proc/mdstat 
ls -l /dev/disk/by-id/ 
 
Pass Criteria: Disk A (verified by SERIAL_A) still serves the degraded RAID 1 array with 9 TB 
readable at ${RAID_MOUNT}, and Disk B (verified by SERIAL_B) appears as an independent 
unmounted block device. Re-record current kernel device letters if they shifted.
```

## Source page 8

```text
None‎
None‎
None‎
6. Phase 3: Create Single-Disk ZFS Pool & Copy 9 TB Dataset 
Step 3.1: Install ZFS Utilities 
sudo apt update && sudo apt install -y zfsutils-linux gdisk 
Step 3.2: [HITL Gate] Wipe Residual FakeRAID Metadata on Disk B ONLY 
Double-check SERIAL_B before running: 
 
sudo wipefs -a <DISK_B_BY_ID> 
sudo sgdisk --zap-all <DISK_B_BY_ID> 
sudo wipefs <DISK_B_BY_ID> 
 
Verification Gate: sudo wipefs <DISK_B_BY_ID> outputs nothing (no isw_raid_member or 
linux_raid_member signatures remain). 
Step 3.3: Create ZFS Pool tank and Unified Dataset tank/data 
sudo zpool create -f \ 
  -o ashift=12 \ 
  -O compression=lz4 \ 
  -O atime=off \ 
  -O xattr=sa \ 
  -O acltype=posixacl \ 
  -O sharenfs=off \ 
  -m /var/mnt/tank \ 
  tank <DISK_B_BY_ID> 
 
sudo zfs create -o recordsize=1M -o atime=off -o compression=lz4 tank/data 
 
Verification Gate: 
 
●​
zpool status tank reports state: ONLINE with ashift=12. 
●​
zfs list -o name,mountpoint,recordsize shows tank at /var/mnt/tank and 
tank/data at /var/mnt/tank/data (1M).
```

## Source page 9

```text
None‎
None‎
None‎
Step 3.4: Copy 9 TB Dataset & Cold Config Backup Inside tmux 
Expected runtime: 12–18 hours. 
 
tmux new -s zfs-migrate 
 
# Copy 9 TB bulk media/torrents into the unified tank/data dataset 
sudo rsync -aHAX --numeric-ids --info=progress2 <RAID_MOUNT>/ /var/mnt/tank/data/ 
 
# Store a cold fallback backup of Compose files and /config directories on ZFS 
sudo mkdir -p /var/mnt/tank/appdata-backup 
sudo cp ~/compose-resolved.yaml /var/mnt/tank/appdata-backup/ 
for app in sonarr radarr plex transmission; do 
  sudo rsync -aHAX --numeric-ids /path/to/host/${app}/ /var/mnt/tank/appdata-
backup/${app}/ 
done 
Step 3.5: Verification Gate (Zero-Diff Dry Run) 
sudo rsync -aHAXn --delete <RAID_MOUNT>/ /var/mnt/tank/data/ 
zfs list tank tank/data 
 
Pass Criteria: Dry-run rsync reports ZERO files to copy, update, or delete, and zfs list reflects 
the expected ~9 TB dataset allocation. Do NOT proceed to Phase 4 until this passes cleanly. 
7. Phase 4: Convert to 2-Way ZFS Mirror & Export Pool 
Step 4.1: [HITL Gate — Point of No Return] Tear Down Legacy RAID & Wipe Disk 
A 
Verify SERIAL_A before executing: 
 
sudo umount <RAID_MOUNT> 
sudo mdadm --stop <RAID_DEVICE> 
sudo wipefs -a <DISK_A_BY_ID> 
sudo sgdisk --zap-all <DISK_A_BY_ID>
```

## Source page 10

```text
None‎
None‎
None‎
sudo wipefs <DISK_A_BY_ID> 
 
Verification Gate: sudo wipefs <DISK_A_BY_ID> outputs nothing. 
Step 4.2: Attach Disk A to Form a 2-Way ZFS Mirror 
Expected resilver runtime: 10–15 hours. Run inside tmux: 
 
sudo zpool attach tank <DISK_B_BY_ID> <DISK_A_BY_ID> 
watch -n 10 zpool status tank 
 
Verification Gate: Resilver completes with 0 errors, and zpool status tank displays both 
<DISK_B_BY_ID> and <DISK_A_BY_ID> as ONLINE under mirror-0. 
Step 4.3: Cleanly Export tank and Shut Down Ubuntu 
sudo zpool export tank 
sudo zpool import 
sudo shutdown -h now 
 
Verification Gate: zpool list returns no pools available and sudo zpool import lists 
tank as ONLINE and ready to import before powering off. 
8. Phase 5: Build Talos Image Factory Schematic & Provision 
Worker Node 
Step 5.1: Request Custom Talos Image Factory Schematic 
Include siderolabs/zfs. If INTEL_GPU_TRANSCODE=true, also include siderolabs/i915 and 
siderolabs/intel-ucode: 
 
cat << 'EOF' > zfs-schematic.yaml 
customization:
```

## Source page 11

```text
None‎
None‎
  systemExtensions: 
    officialExtensions: 
      - siderolabs/zfs 
      # Uncomment below if Plex uses Intel QuickSync hardware transcoding: 
      # - siderolabs/i915 
      # - siderolabs/intel-ucode 
EOF 
 
SCHEMATIC_ID=$(curl -sX POST --data-binary @zfs-schematic.yaml https://
factory.talos.dev/schematics -H "Content-Type: application/yaml" | jq -r '.id') 
echo "Schematic ID: ${SCHEMATIC_ID}" 
 
Verification Gate: SCHEMATIC_ID is a valid 64-character SHA-256 string. 
Step 5.2: Patch Worker Machine Configuration 
Update the worker Talos machine config (or repository patch file if GitOps-managed) with: 
 
machine: 
  install: 
    disk: <OS_BOOT_DISK> # MUST be OS SSD — NEVER either 10 TB HDD 
    image: factory.talos.dev/metal-installer/<SCHEMATIC_ID>:<TALOS_VERSION> 
  kernel: 
    modules: 
      - name: zfs 
        parameters: 
          - zfs_arc_max=4294967296 # Tune to host RAM (4 GiB example) 
 
Validate locally: 
 
talosctl validate --config worker.yaml --mode metal 
Step 5.3: [HITL Gate] Boot Talos ISO & Apply Configuration 
Boot the host from https://factory.talos.dev/image/<SCHEMATIC_ID>/
<TALOS_VERSION>/metal-amd64.iso, then apply the worker config:
```

## Source page 12

```text
None‎
None‎
talosctl apply-config --insecure --nodes <TALOS_NODE_IP> --file worker.yaml 
Step 5.4: Verification Gate (Node, ZFS Extension & Auto-Import) 
kubectl get nodes -o wide 
talosctl -n <TALOS_NODE_IP> get extensions 
talosctl -n <TALOS_NODE_IP> read /proc/modules | grep zfs 
talosctl -n <TALOS_NODE_IP> ls /var/mnt/tank/data 
# If INTEL_GPU_TRANSCODE=true: 
talosctl -n <TALOS_NODE_IP> ls /dev/dri 
 
Pass Criteria: Node is Ready, zfs extension and kernel module are active, and /var/mnt/tank/
data displays the migrated directory tree. 
 
Fallback Remediation (HostID Mismatch): If /var/mnt/tank/data is empty on first boot due to a 
residual Ubuntu hostid check, launch a one-time privileged debug pod pinned to 
<TALOS_NODE_NAME> and run nsenter --mount=/proc/1/ns/mnt -- zpool import -f 
tank. Subsequent reboots will auto-import cleanly via zfs-service. 
9. Phase 6: Deploy Kubernetes Media Workloads 
Author manifests matching the target cluster's deployment workflow (GitOps/ArgoCD, Kustomize, 
Helm, or raw YAML) adhering to these requirements: 
Workload Specification Rules 
1.​ Deployment Strategy: Set replicas: 1 and strategy.type: Recreate on every app 
using an RWO NVMe PVC. 
2.​ Volume Tiering: 
○​
Mount <app>-config (PersistentVolumeClaim on <NVME_STORAGE_CLASS>) 
at /config. 
○​
Pattern A (Default — Highest Performance & Native Hardlinks): Pin pods to 
<TALOS_NODE_NAME> via nodeSelector and mount /var/mnt/tank/data via 
hostPath (type: Directory) at the exact container path 
(<CONTAINER_DATA_PATH>) used in Docker Compose so Sonarr/Radarr root folders 
and Transmission .resume paths work unchanged.
```

## Source page 13

```text
None‎
○​
Pattern B (Optional Multi-Node Failover): If cross-node pod scheduling is required 
later, deploy an in-cluster NFS server pinned to <TALOS_NODE_NAME> exporting /
var/mnt/tank/data, and replace hostPath with an RWX NFS PVC. 
3.​ UID/GID Handling: 
○​
For lscr.io/linuxserver/* images: pass PUID and PGID env vars and leave 
pod-level runAsUser unset so s6-overlay initializes as root and drops privileges 
cleanly. 
○​
For rootless images (e.g., ghcr.io/onedr0p/*): set pod.spec.securityContext 
(runAsUser, runAsGroup, fsGroup) to PUID/PGID. 
4.​ Hardware Transcoding (Plex): If INTEL_GPU_TRANSCODE=true, request gpu.intel.com/
i915: 1 (preferred via intel-device-plugins-gpu) or mount /dev/dri. 
5.​ Service Naming: Create a ClusterIP Service per app in namespace media using the 
exact Docker Compose service names (sonarr, radarr, plex, transmission) so inter-
app URLs (e.g., http://transmission:9091) resolve automatically without 
reconfiguration. 
Reference Manifest Template (sonarr) 
apiVersion: apps/v1 
kind: Deployment 
metadata: 
  name: sonarr 
  namespace: media 
spec: 
  replicas: 1 
  strategy: 
    type: Recreate 
  selector: 
    matchLabels: 
      app: sonarr 
  template: 
    metadata: 
      labels: 
        app: sonarr 
    spec: 
      nodeSelector: 
        kubernetes.io/hostname: <TALOS_NODE_NAME> 
      containers: 
        - name: sonarr 
          image: lscr.io/linuxserver/sonarr:latest
```

## Source page 14

```text
env: 
            - name: PUID 
              value: "<PUID>" 
            - name: PGID 
              value: "<PGID>" 
            - name: TZ 
              value: "<TZ>" 
          ports: 
            - containerPort: 8989 
          volumeMounts: 
            - name: config 
              mountPath: /config 
            - name: data 
              mountPath: <CONTAINER_DATA_PATH> 
      volumes: 
        - name: config 
          persistentVolumeClaim: 
            claimName: sonarr-config 
        - name: data 
          hostPath: 
            path: /var/mnt/tank/data 
            type: Directory 
--- 
apiVersion: v1 
kind: Service 
metadata: 
  name: sonarr 
  namespace: media 
spec: 
  selector: 
    app: sonarr 
  ports: 
    - port: 8989 
      targetPort: 8989 
 
(Replicate this structure for radarr [port 7878], transmission [port 9091 + peer port], plex [port 
32400 + optional hostNetwork: true or LoadBalancer/Gateway route + GPU resource], and any 
remaining apps in APP_LIST.)
```

## Source page 15

```text
10. Phase 7: End-to-End Acceptance Criteria & Post-Migration 
Cleanup 
Check 
Method / Command 
Pass Criteria 
ZFS Mirror & Reboot Resilience 
Reboot <TALOS_NODE_NAME> via 
talosctl reboot; check 
talosctl ls /var/mnt/tank/
data 
Pool auto-imports cleanly on 
reboot with zero manual 
intervention 
Atomic Hardlink Check 
Inside a media pod, create a test 
file in <CONTAINER_DATA_PATH>/
torrents/.hltest, run ln into 
<CONTAINER_DATA_PATH>/
media/.hltest, compare stat 
-c %i 
Identical inode numbers 
confirmed; remove both test files 
afterward 
Pod & PVC Health 
kubectl -n media get 
pods,pvc -o wide 
All PVCs Bound on 
<NVME_STORAGE_CLASS>; all pods 
Running with 0 crash loops 
Sonarr / Radarr Integrity 
Open UI -> System -> Status & 
Settings -> Download Clients 
Existing library intact, zero 
"Missing root folder" alerts, 
Transmission connection test 
succeeds 
Transmission State 
Open UI / RPC status 
Existing torrents show Seeding 
(no No data found errors) 
Plex Playback & GPU 
Play media stream (and test 
transcode if enabled) 
Watch history and metadata 
intact; hardware transcode (hw) 
active if QuickSync enabled 
Cold Backup Cleanup 
After 7+ days of stable operation 
Optionally delete /var/mnt/
tank/appdata-backup
```

