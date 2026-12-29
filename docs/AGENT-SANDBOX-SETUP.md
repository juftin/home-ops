# Agent Sandboxes Setup

Isolated AI agent sandboxes run in the `agents` namespace (`kubernetes/workloads/apps/agents/`).
Each sandbox runs inside its own **Kata Containers** Cloud Hypervisor microVM (`RuntimeClass` `kata`)
with a Docker-in-Docker (`dind`) sidecar, strict Cilium network isolation, and private Tailscale
reachability.

## Architecture

| Layer                  | Configuration                                                                                                                                                                                                          |
| ---------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **MicroVM runtime**    | `RuntimeClass` `kata` (Cloud Hypervisor) from `siderolabs/kata-containers` on Talos                                                                                                                                    |
| **Network isolation**  | `CiliumNetworkPolicy` scoped to `app.kubernetes.io/component: agent-sandbox` (default-deny; DNS + public internet only; blocks host, nodes, API server, RFC1918, `100.64.0.0/10`, link-local, and inter-agent traffic) |
| **K8s API hardening**  | `automountServiceAccountToken: false` and `enableServiceLinks: false`                                                                                                                                                  |
| **Persistent `$HOME`** | One `longhorn-backup` PVC per agent (`Prune=false`, daily SeaweedFS S3 backups at 02:30 UTC, retain 7); work lives under `~/workspace`                                                                                 |
| **DinD storage**       | Dedicated `longhorn-agent-dind` PVC (`numberOfReplicas: "1"`, `strict-local`, `ext4`, no backups) for native `overlay2`                                                                                                |
| **Blast radius**       | `ResourceQuota` + `LimitRange` capping CPU, memory, storage, and pod count                                                                                                                                             |
| **Tailscale access**   | Option A: `tailscale-agent-gateway` Envoy Gateway (`loadBalancerClass: tailscale`, `tag:agent-gateway`); Option B: direct per-agent `LoadBalancer` Service (`tag:k8s-agent`)                                           |

The `agents` namespace carries `pod-security.kubernetes.io/enforce: privileged` (matching
`longhorn-system` and `spegel`) because the `dind` sidecar requires `privileged: true` inside its
microVM. The existing `paseo`/`t3code`/`herdr`/`openclaw`/`rex` apps are unchanged.

## Prerequisites & Talos Rollout

1. Confirm hardware virtualization (Intel VT-x / AMD-V) is enabled in BIOS and `/dev/kvm` exists on
   all three nodes:

   ```sh
   talosctl -n 192.168.1.55 list /dev/ | grep kvm
   talosctl -n 192.168.1.179 list /dev/ | grep kvm
   talosctl -n 192.168.1.154 list /dev/ | grep kvm
   ```

2. The Talos schematic in `talos/talconfig.yaml`
   (`f1aa29f1a2bdc1d30c5ef624de6d0ff68ac10370eae4ed4c2ba2ef70ae8b6c32`) keeps
   `siderolabs/iscsi-tools` and `siderolabs/util-linux-tools` (required by Longhorn) alongside
   `siderolabs/kata-containers`. `talos/patches/global/machine-kubelet.yaml` labels every node
   `node.kubernetes.io/kata-capable=true`.

3. Regenerate configs and roll the three nodes **one at a time** (wait for etcd and Longhorn
   replicas to stabilize before moving to the next node):

   ```sh
   task talos:generate-config
   task talos:apply-node IP=192.168.1.55
   task talos:upgrade-node IP=192.168.1.55
   ```

4. Apply the tightened Tailscale ACL snippet from [Tailscale setup](TAILSCALE-SETUP.md#agent-sandbox-acls)
   in the Tailscale admin console before exposing sandboxes.

## Tailscale Exposure Patterns

### Option A: Envoy Gateway over Tailscale (default)

`envoy-tailscale-gateway.yaml` creates an `EnvoyProxy` with `loadBalancerClass: tailscale`
(`tailscale.com/hostname: agent-gateway`, `tailscale.com/tags: tag:agent-gateway`) referenced via
`Gateway.spec.infrastructure.parametersRef`. This leaves the shared `envoy-external` and
`envoy-internal` Gateways untouched. Each agent attaches an `HTTPRoute` to `tailscale-agent-gateway`.

### Option B: Direct Per-Agent Tailscale Service (arbitrary TCP / SSH)

For non-HTTP ports, add a `Service` with `loadBalancerClass: tailscale` and a matching
`fromEndpoints` rule in `cilium-network-policy.yaml`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: agent-coder-tailscale
  namespace: agents
  annotations:
    tailscale.com/hostname: agent-coder
    tailscale.com/tags: tag:k8s-agent
spec:
  type: LoadBalancer
  loadBalancerClass: tailscale
  selector:
    app.kubernetes.io/name: agent-coder
  ports:
    - name: dev-http
      port: 8080
      targetPort: dev-http
    - name: dev-alt
      port: 3000
      targetPort: dev-alt
```

Ad-hoc access always works via `kubectl -n agents port-forward sts/agent-coder 8080:8080`.

## Container Images

- `docker/agent-base/Dockerfile` — shared Debian Trixie base with `docker-cli`, `docker-buildx`,
  `git`, `curl`, `jq`, `openssh-client`, `tini`, non-root user `agent` (UID/GID 1000), and
  `DOCKER_HOST=unix:///var/run/docker.sock`.
- `docker/agent-coder/Dockerfile` — extends the same `agent-base/install.sh` layer with the shared
  `agent-tools` CLI bundle (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`, etc.).

Both images are auto-discovered by `.github/workflows/containers.yaml` and tracked with `:latest`
and `imagePullPolicy: Always`. The upstream `docker:27.5.1-dind` sidecar image is pinned for
reproducibility and Renovate updates.

## Acceptance & Security Verification

Before running untrusted prompts, exec into `agent-coder`:

```sh
kubectl -n agents exec -it sts/agent-coder -c agent -- bash
```

Verify all of the following:

1. **MicroVM kernel isolation**: `uname -r` differs from the Talos host kernel (`talosctl -n <ip> get os`).
2. **Docker-in-Docker & `overlay2`**: `docker info --format '{{.Driver}}'` prints `overlay2` (fail if `vfs`), and `docker run --rm hello-world` succeeds.
3. **Public internet access**: `curl -I https://api.github.com` returns HTTP `200`.
4. **Blocked egress**: `curl --max-time 3` to `https://10.43.0.1` (K8s API), a node IP, a LAN IP, a tailnet device IP, another pod IP, and `http://169.254.169.254` all time out.
5. **Inbound Tailscale reachability**: From an admin tailnet device, reach `http://agent-gateway.<tailnet-DNS-suffix>` (Option A) or the per-agent Service (Option B). Verify non-admin devices/tags cannot connect once ACLs are tightened.
6. **No K8s credentials**: `ls /var/run/secrets/kubernetes.io` fails (directory does not exist) and `env | grep _SERVICE_HOST` returns nothing.
7. **Persistence**: Write a test file in `~/workspace`, delete the pod, confirm the file survives restart and the `home-agent-coder-0` PVC shows up under the `backup-only` Longhorn RecurringJob group.

## Fallback: `kata-qemu`

If Cloud Hypervisor (`kata`) hits any compatibility quirk with `docker:27.5.1-dind` or Longhorn
block-device attachment, change `handler: kata` to `handler: kata-qemu` in
`kubernetes/workloads/apps/agents/runtimeclass.yaml`. No Talos rebuild or reboot is required
because `siderolabs/kata-containers` bundles both handlers.
