# Talos & Node Provisioning

The `talos/` directory defines the [Talos Linux](https://www.talos.dev/) cluster configuration managed with [talhelper](https://budimanjojo.github.io/talhelper/).

## Layout

| Path                        | Purpose                                                                                             |
| --------------------------- | --------------------------------------------------------------------------------------------------- |
| `talos/talconfig.yaml`      | Cluster endpoint (`192.168.1.145`), pod/service CIDRs, node inventory, disk mounts, and patch list  |
| `talos/talenv.yaml`         | Pinned `talosVersion` and `kubernetesVersion` (Renovate-tracked)                                    |
| `talos/talsecret.sops.yaml` | SOPS-encrypted Talos cluster secrets bundle (PKI, etcd, and bootstrap tokens)                       |
| `talos/patches/global/`     | Machine patches applied to every node (containerd, kubelet subnet, DNS, sysctls, NTP)               |
| `talos/patches/controller/` | Control-plane-only patches (control-plane scheduling, disabled CoreDNS/kube-proxy for Cilium, etcd) |
| `talos/clusterconfig/`      | Gitignored generated per-node machine configs and `talosconfig`                                     |

### Key Cluster Defaults

- **Cluster API VIP**: `https://192.168.1.145:6443` (shared across control-plane nodes via Talos Layer-2 VIP)
- **Node subnet**: `192.168.1.0/24` (gateway `192.168.1.1`; enforced by `machine.kubelet.nodeIP.validSubnets` and `cluster.etcd.advertisedSubnets`)
- **Pod / Service CIDRs**: `10.42.0.0/16` / `10.43.0.0/16`
- **CNI & kube-proxy**: Built-in CNI (`cniConfig.name: none`), CoreDNS, and `kube-proxy` are disabled so Cilium handles networking and DNS is managed as a Helm release.
- **Node-local and distributed storage**: Each node mounts its data disk at `/var/mnt/storage` (exposed to kubelet via `rshared` `extraMounts` in `talos/patches/global/machine-kubelet.yaml`), which `local-path-provisioner` consumes at `/var/mnt/storage/local-path-provisioner` and Longhorn consumes at `/var/mnt/storage/longhorn`.

______________________________________________________________________

## Image Factory Schematics & Boot ISO

Node installer images come from [Talos Image Factory](https://factory.talos.dev/).

- Current schematic ID in `talos/talconfig.yaml`: `613e1592b2da41ae5e265e8789429f22e121aab91cb4deb6bc3c0b6262961245` (includes `siderolabs/iscsi-tools` and `siderolabs/util-linux-tools` for Longhorn distributed storage).
- If new hardware requires additional system extensions (such as `siderolabs/intel-ucode`, `siderolabs/amd-ucode`, or GPU/storage drivers), build a schematic at [factory.talos.dev](https://factory.talos.dev/) and record the resulting schematic ID on that node's `talosImageURL`.

Download the matching bare-metal ISO for the pinned `talosVersion` in `talos/talenv.yaml`:

```sh
TALOS_VERSION=$(yq '.talosVersion' talos/talenv.yaml)
SCHEMATIC_ID="613e1592b2da41ae5e265e8789429f22e121aab91cb4deb6bc3c0b6262961245"

curl -fLo "metal-amd64-${TALOS_VERSION}.iso" \
  "https://factory.talos.dev/image/${SCHEMATIC_ID}/${TALOS_VERSION}/metal-amd64.iso"
```

Flash the ISO to a USB drive (e.g. with `dd`, Balena Etcher, or Ventoy).

______________________________________________________________________

## Provisioning a New Node

Use this workflow to add a new bare-metal node to the **existing** cluster.

> [!IMPORTANT]
> Do **not** run `task bootstrap:talos` when adding a node to an existing cluster. `talosctl bootstrap` initializes a brand-new etcd cluster and is only for initial cluster creation (see [Cluster Bootstrap](BOOTSTRAP.md)).

### 1. Prepare Hardware & Boot into Maintenance Mode

1. In the machine's BIOS/UEFI:
   - Enable virtualization (VT-x / AMD-V) and disable Secure Boot (`secureboot: false`).
   - Set boot order so the internal NVMe/SSD boots first after installation, and boot once from the Talos USB drive.
2. Connect the node to the `192.168.1.0/24` LAN.
3. Wait for the Talos console to reach **maintenance mode** and note the temporary DHCP IP address shown on screen (referred to as `<DHCP_IP>` below).

### 2. Inspect Hardware (Disks & Network Interface)

Query the node over the insecure maintenance API to identify the OS disk, data disk, and primary NIC MAC address. Use the persistent `/dev/disk/by-id/` paths for both disks.

```sh
# List disks with their serial numbers and WWIDs
talosctl --nodes <DHCP_IP> get disks --insecure

# List network interfaces and MAC addresses (hardwareAddr)
talosctl --nodes <DHCP_IP> get links --insecure
```

Pick a static IP in `192.168.1.0/24` that is outside your router's DHCP pool and not in use by existing nodes, the API VIP (`192.168.1.145`), or Cilium LoadBalancer services (see [Networking & DNS](NETWORKING.md#lan-ip-allocation-1921681024)).

### 3. Choose Node Role (Control Plane vs. Worker)

- **Control plane (`controlPlane: true`)**: Participates in etcd and shares the `192.168.1.145` API VIP. Maintain an **odd** number of control-plane nodes for etcd quorum (1, 3, or 5). When scaling up from 1 control plane to HA, provision 2 additional control-plane nodes together (for 3 total) rather than stopping at 2.
- **Worker (`controlPlane: false`)**: Runs workloads only, does not join etcd, and must **not** declare the `vip` block.

### 4. Add the Node to `talos/talconfig.yaml`

Add a new entry under `nodes:` in `talos/talconfig.yaml`:

```yaml
  - hostname: hp-elitedesk-800-g6-4
    ipAddress: 192.168.1.56
    installDisk: /dev/disk/by-id/nvme-REPLACE_WITH_OS_DISK_ID
    machineSpec:
      secureboot: false
    talosImageURL: factory.talos.dev/installer/<schematic-id>
    controlPlane: true # set to false for a worker node
    machineDisks:
      - device: /dev/disk/by-id/nvme-REPLACE_WITH_DATA_DISK_ID
        partitions:
          - mountpoint: /var/mnt/storage
    networkInterfaces:
      - deviceSelector:
          hardwareAddr: aa:bb:cc:dd:ee:ff
        dhcp: false
        addresses:
          - 192.168.1.56/24
        routes:
          - gateway: 192.168.1.1
            network: 0.0.0.0/0
        mtu: 1500
        # Include vip ONLY when controlPlane: true
        vip:
          ip: 192.168.1.145
```

> [!NOTE]
> `kubernetes/workloads/kube-system/cilium/networks.yaml` pins `spec.interfaces` to `^enp3s0$`. If
> a new node's primary LAN interface has a different name, add it to `spec.interfaces` so it can
> participate in Cilium L2 LoadBalancer announcements.

### 5. Validate & Generate Machine Configs

Ensure `age.key` is present at the repo root, then validate and render all node configs into `talos/clusterconfig/`:

```sh
(cd talos && talhelper validate talconfig talconfig.yaml)
task talos:generate-config
```

This creates `talos/clusterconfig/kubernetes-<hostname>.yaml` and updates `talos/clusterconfig/talosconfig` to include the new node.

### 6. Apply the Configuration to the New Node

Apply the generated config to the node's temporary DHCP IP while it is in maintenance mode:

```sh
talosctl apply-config --insecure \
  --nodes <DHCP_IP> \
  --file talos/clusterconfig/kubernetes-<hostname>.yaml
```

Remove the USB drive when the node reboots. Talos will install to `installDisk`, format and mount `/var/mnt/storage`, bring up its static IP, and join the cluster automatically using the shared secrets in `talsecret.sops.yaml`.

### 7. Verify the Node Joined Cleanly

Once the node boots onto `<STATIC_IP>`:

```sh
# Confirm Talos health and cluster membership
talosctl --nodes <STATIC_IP> health
talosctl --nodes <STATIC_IP> get members

# Confirm the data disk is mounted at /var/mnt/storage
talosctl --nodes <STATIC_IP> mounts | grep /var/mnt/storage

# Confirm Kubernetes sees the node Ready and DaemonSets (Cilium, vlagent, Longhorn, etc.) are running
kubectl get nodes -o wide
kubectl get pods -A -o wide --field-selector spec.nodeName=<hostname>
```

If you added a control-plane node, also verify etcd quorum:

```sh
talosctl --nodes <STATIC_IP> etcd members
```

### 8. Commit Changes

Update the Hardware tables in `README.md` and `docs/index.md` and the LAN IP table in
`docs/NETWORKING.md`, run `task lint` and `task dev:validate`, and open a PR with the updated
`talos/talconfig.yaml`.

______________________________________________________________________

## Day-2 Operations

All Talos tasks are defined in `.taskfiles/talos/Taskfile.yaml` and require `age.key` and tools installed via `mise install`:

```sh
# Render machine configs and talosconfig into talos/clusterconfig/
task talos:generate-config

# Apply updated machine config to an existing node
task talos:apply-node IP=192.168.1.55

# Upgrade Talos on a node to the version in talos/talenv.yaml
task talos:upgrade-node IP=192.168.1.55

# Upgrade Kubernetes control plane and kubelets to talos/talenv.yaml
task talos:upgrade-k8s

# Take an etcd snapshot (writes to etcd-snapshots/; see STORAGE-AND-BACKUPS.md)
task talos:etcd-snapshot
```

### Decommissioning a Node

To cleanly remove a node from the cluster:

```sh
# 1. Drain workloads off the node
kubectl drain <hostname> --ignore-daemonsets --delete-emptydir-data

# 2. Control-plane nodes only: leave etcd before resetting
talosctl --nodes <STATIC_IP> etcd leave

# 3. Wipe and reboot the node back to maintenance mode
talosctl --nodes <STATIC_IP> reset --graceful=true --reboot

# 4. Remove the Node object from Kubernetes
kubectl delete node <hostname>
```

Then remove the node from `talos/talconfig.yaml` and run `task talos:generate-config` to update `talosconfig`.
