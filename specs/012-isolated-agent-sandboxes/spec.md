# Isolated AI agent sandboxes

## User story

A homelab operator runs untrusted, autonomous agent workloads that need root, Docker-in-Docker, and
public internet access. They reach each sandbox privately over Tailscale. A compromised or runaway
agent cannot reach the nodes, other workloads, the Kubernetes API, the LAN, or the tailnet.

## Requirements

- Each sandbox pod runs in its own Kata Containers microVM (`RuntimeClass` `kata`), so root and
  privileged escapes stay inside a disposable guest kernel.
- Sandboxes live in a dedicated `agents` namespace, with default-deny Cilium policy. Egress allows
  only CoreDNS and public internet addresses; RFC1918, CGNAT/Tailscale (`100.64.0.0/10`),
  link-local, node, and API-server addresses are denied.
- Sandbox pods have no ServiceAccount token and no service-link environment variables.
- Sandboxes run Docker-in-Docker through a `dind` sidecar sharing the Docker socket and the
  agent's persistent `$HOME` PVC (with work under `~/workspace`, mounted at the same path in both
  containers so `docker` bind mounts match). The `$HOME` PVC uses Longhorn's existing
  `longhorn-backup` `StorageClass` with `argocd.argoproj.io/sync-options: Prune=false` (daily
  backups to the in-cluster SeaweedFS S3 backup store, retain 7). `/var/lib/docker` uses dedicated
  single-replica `strict-local` ext4 Longhorn **block storage** with no backups so `overlay2` works
  natively without `vfs` fallback or bloating backups with cached layers. A shared `agent-base`
  image carries only the Docker CLI and common tools; per-agent images extend it.
- Sandboxes are reachable privately over Tailscale, either through a dedicated Envoy Gateway
  exposed by the Tailscale operator (HTTP/WebSocket) or a per-agent Tailscale `Service` (raw TCP/SSH).
  Tailscale never runs inside an agent pod. `kubectl port-forward` keeps working.
- A `ResourceQuota` and `LimitRange` cap CPU, memory, ephemeral storage, and pod count in `agents`.
- Platform guardrails (namespace, RuntimeClass, policy, quota, gateway) and per-agent workloads are
  separate Argo CD Applications so agent images change without touching security policy.
- Everything is declarative and Git-driven; no secrets in Git; Renovate tracks versions.

## Out of scope

- Per-agent authentication beyond Tailscale ACLs.
- Running the existing `paseo`/`t3code`/`openclaw`/`herdr`/`rex` apps in Kata. They stay as-is.
- Multi-tenant isolation between agents (agents are isolated from everything else; inter-agent
  traffic is denied but all agents share the quota).

## Assumptions (confirm in review)

- All 3 nodes (`hp-elitedesk-800-g6-1`, `-2`, `-3`) expose `/dev/kvm` (VT-x enabled in BIOS; the
  EliteDesk 800 G6 supports it).
- The Talos `siderolabs/kata-containers` extension (`3.32.0` on Talos `v1.13.14`) registers a `kata`
  handler (Cloud Hypervisor) and a `kata-qemu` handler. The spec uses `kata`.
- Adding the extension requires a new Image Factory schematic that **retains**
  `siderolabs/iscsi-tools` and `siderolabs/util-linux-tools` (required by Longhorn) alongside
  `siderolabs/kata-containers`, followed by a rolling Talos upgrade (reboot) of all 3 nodes.
- The repo's conventions supersede the source proposal's layout: workloads live under
  `kubernetes/workloads/`, and the `ApplicationSet` derives namespaces from folders.

## Acceptance

Before running untrusted prompts, exec into the test agent (`-c agent`):

1. `uname -r` differs from the Talos host kernel.
2. `docker run --rm hello-world` succeeds (DinD, with a working storage driver; `vfs` fallback is a failure).
3. `curl -I https://api.github.com` returns 200.
4. `curl --max-time 3` to the Kubernetes API (`10.43.0.1`), a LAN IP, a node IP, a tailnet device IP,
   another pod IP, and `169.254.169.254` all time out. Test service and direct pod addresses.
5. A tailnet device reaches the agent over the Tailscale hostname (Envoy route and direct Service).
6. `/var/run/secrets/kubernetes.io` does not exist; `env` has no `*_SERVICE_HOST` variables.
7. A fork bomb or large build stays inside the quota and does not degrade other workloads or nodes.
8. Offline render validation (`task lint`, `task dev:validate:ci`) passes.
