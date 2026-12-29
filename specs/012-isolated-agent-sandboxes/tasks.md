# Isolated agent sandboxes tasks

- [x] Resolve design decisions in `plan.md` (3-node topology, Longhorn block storage, tightened Tailscale ACLs, PSA label, hybrid image tags).
- [ ] Verify `/dev/kvm` on all 3 nodes (`talosctl -n <ip> list /dev/ | grep kvm`).
- [ ] Create the Image Factory schematic with `siderolabs/iscsi-tools`, `siderolabs/util-linux-tools`, and `siderolabs/kata-containers`; update `talosImageURL`; label nodes; roll nodes one at a time; update `docs/TALOS.md` and `README.md` hardware count.
- [x] Add `RuntimeClass` `kata` (with overhead and node selector).
- [x] Add `kubernetes/workloads/apps/agents/` Kustomization: namespace labels (`pod-security.kubernetes.io/enforce: privileged`), Longhorn `strict-local` `StorageClass` for DinD block storage, `ResourceQuota`, `LimitRange`.
- [x] Add the `agents` `CiliumNetworkPolicy` (default-deny, DNS + world egress, `egressDeny`, scoped ingress).
- [x] Add `docker/agent-base` and `docker/agent-coder` images; confirm the containers workflow builds them.
- [x] Add the hardened `agent-coder` workload with the `dind` sidecar, `$HOME` (with `~/workspace`) on `longhorn-backup` (`Prune=false`), and `/var/lib/docker` on the `strict-local` ext4 Longhorn PVC.
- [x] Add the Tailscale-exposed Envoy Gateway (`EnvoyProxy` via `infrastructure.parametersRef`) and `HTTPRoute`; document Option B Service.
- [x] Document tightened Tailscale ACLs (`tag:agent-gateway`, `tag:k8s-agent`) in `docs/TAILSCALE-SETUP.md`.
- [x] Write `docs/AGENT-SANDBOX-SETUP.md`; update `README.md` and `docs/ARCHITECTURE.md`.
- [x] Run `pre-commit` lint and offline render + Kubeconform validation.
- [ ] Branch-test with `task dev:start`; run all acceptance checks from `spec.md`; always `task dev:stop`.
- [ ] Open a PR linking the spec artifacts by commit permalink.
