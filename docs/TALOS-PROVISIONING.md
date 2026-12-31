# Talos Node Provisioning Notes

Practical learnings from provisioning HP EliteDesk 800 G6 Mini nodes with Talos Linux.

## BIOS / UEFI Settings

- **Disable Fast Boot**: Fast Boot can skip USB device initialization, preventing the node from
  booting the Talos installer USB.
- **Disable Secure Boot**: Required when using `secureboot: false` in `talos/talconfig.yaml` with
  standard (non-SecureBoot) Talos images.
- **Boot Order**: Place USB above internal NVMe drives while provisioning, then remove the USB
  drive after installation completes.

## Existing Talos Partitions on Secondary Disks

If a secondary disk (e.g., `/dev/nvme0n1`, intended for `/var/mnt/storage`) previously had Talos
installed, `talosctl apply-config` may detect and mount `EPHEMERAL` from `/dev/nvme0n1p4` instead
of performing a fresh install onto `/dev/nvme1n1`. Symptoms include:

- `talosctl get mounts` shows `EPHEMERAL` mounted on `/dev/nvme0n1p4`
- `talosctl dmesg` logs
  `error writing kubelet PKI: open /etc/kubernetes/bootstrap-kubeconfig: read-only file system`

Fix by wiping/resetting the node (`talosctl reset --graceful=false --reboot`) and re-applying the
config so Talos installs cleanly onto `/dev/nvme1n1`.

## Headless Provisioning Without a Monitor Near Ethernet

- **Wi-Fi-to-Ethernet Bridge**: Use a travel router (e.g., GL.iNet Beryl AX / GL-MT3000) in
  **Extender mode** (bridges Wi-Fi to LAN on `192.168.1.x`) or **Repeater mode** (`192.168.8.x`)
  to connect the node to the network right next to a monitor while running
  `talosctl apply-config --insecure`.
- **Direct NVMe Flash**: Alternatively, flash the Talos metal image (`.raw.zst` / `.raw.xz`)
  directly onto the OS NVMe using a USB-NVMe enclosure, then boot without a USB drive.
