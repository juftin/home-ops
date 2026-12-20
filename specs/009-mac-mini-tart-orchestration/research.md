# Phase 0 Research: Mac Mini Virtual Machine Orchestration

**Feature**: `009-mac-mini-tart-orchestration`
**Date**: 2026-12-19

## Decision 1: Orchestrator Architecture (Cluster Control Plane + External Mac Worker)

- **Decision**: Deploy **Orchard Controller** (`ghcr.io/cirruslabs/orchard`) inside the Talos Linux Kubernetes cluster under `kubernetes/workloads/apps/orchard/` (namespace `orchard`, ArgoCD sync wave 3), and run **Orchard Worker** natively on the Apple Silicon Mac Mini via `launchd` dialing outbound to the controller over Tailscale.
- **Rationale**:
  - Apple's `Virtualization.framework` requires bare-metal Apple Silicon macOS hosts and caps concurrent macOS VMs at 2 per physical Mac. Running the worker natively on macOS respects hardware/EULA constraints while letting Kubernetes host the declarative, GitOps-managed control plane.
  - Because Orchard Worker dials *out* to the controller, no inbound ports need to be opened on the Mac Mini's LAN or public interface (`FR-002`).
  - Reuses the repository's existing `app-template` Helm chart pattern (same as `kubernetes/workloads/apps/echo/`), ArgoCD `ApplicationSet` auto-discovery, `ExternalSecret` + 1Password secret management, and Tailscale private mesh.
- **Alternatives considered**:
  - *Joining a Linux Tart VM as a Talos cluster node*: Does not give the cluster macOS VM capabilities and introduces nested virtualization/bridged networking complexity.
  - *Running everything standalone on the Mac Mini (cron/SSH scripts)*: Violates the GitOps/declarative control plane goal (`FR-001`, `FR-007`) and loses cluster-side observability and scheduling.
  - *Custom Kubernetes Operator calling SSH directly*: Reinvents Orchard's VM lifecycle, worker registration, label matching, and FIFO queueing.

## Decision 2: Disposable VM Network Isolation

- **Decision**: Enforce **Softnet** (`--net-softnet`) for all ephemeral macOS VMs launched by Tart/Orchard.
- **Rationale**:
  - Default `Virtualization.framework` NAT/bridged networking exposes LAN subnets, sibling VMs, and suffers from 24-hour DHCP lease exhaustion on high-churn ephemeral runners.
  - Softnet (developed by Cirrus Labs for Tart) enforces anti-spoofing (MAC/IP binding), blocks private RFC1918/LAN/host/sibling-VM traffic, shortens DHCP lease times (~10 minutes), and permits only globally routable outbound IPv4 traffic—directly satisfying `FR-006` (outbound internet only by default).
  - If a future agent sandbox requires access to a specific internal cluster endpoint, Softnet or a tightly scoped Tailscale ACL can be opted in for that specific VM profile rather than relaxing the default.
- **Alternatives considered**:
  - *Default macOS NAT*: Allows lateral LAN/host probing and causes DHCP exhaustion under repeated ephemeral runs.
  - *Bridged networking (`--net-bridged`)*: Places untrusted/ephemeral VMs directly on the home LAN; violates least privilege.
  - *Full Tailscale mesh inside every VM*: Over-broad blast radius for CI jobs and disposable agent sandboxes.

## Decision 3: Capacity & Contention Management

- **Decision**: Use Orchard's built-in **shared FIFO queue** backed by a worker capacity cap of `2` concurrent macOS VMs.
- **Rationale**:
  - Matches the resolved `FR-005` requirement: both CI jobs and agent/workspace sandbox requests draw from the same pool on a first-come, first-served basis so neither workload wastes 50% of the Mac Mini when the other is idle.
  - Avoids custom scheduler logic until real contention patterns warrant priority tiers or reserved slots.
- **Alternatives considered**:
  - *1 reserved CI slot + 1 reserved sandbox slot*: Guarantees immediate availability but wastes half the hardware during single-workload bursts.
  - *Custom priority proxy in front of Orchard*: Adds moving parts that aren't justified for a single-host homelab.

## Decision 4: Ephemeral GitHub Actions Runner Strategy

- **Decision**: Run ephemeral, single-use GitHub Actions runners inside Orchard-managed macOS VMs targeting an explicitly configured allowlist of trusted repositories, using short-lived JIT runner registration tokens generated on demand per job and destroyed immediately after completion.
- **Rationale**:
  - Directly satisfies Story 3 and `FR-009` without exposing long-lived static runner tokens inside VM images or version control.
  - Each job clones an immutable OCI base image (e.g., cached macOS base image with Xcode/CLI tools and `actions-runner`), runs exactly one job (`--ephemeral`), and is deleted by the runner orchestrator on completion, failure, cancellation, or TTL expiry (`FR-003`, `FR-011`).
  - Forks and untrusted external PRs are blocked via GitHub repository/workflow settings and explicit repository allowlisting.
- **Alternatives considered**:
  - *Persistent self-hosted runner directly on the Mac Mini host*: Pollutes host state across runs, leaks caches/secrets between repos, and risks host compromise.
  - *Paid GitHub-hosted macOS runners*: Costs 10x Linux runner minutes and cannot integrate with local cluster orchestration.

## Decision 5: Secret Management & Controller Exposure

- **Decision**:
  - Store `ORCHARD_BOOTSTRAP_ADMIN_TOKEN` and GitHub App / PAT credentials (for JIT runner registration tokens) in 1Password and sync them into the `orchard` namespace via `ExternalSecret`.
  - Expose the Orchard Controller API privately inside the cluster (`orchard.orchard.svc.cluster.local`) and over **Tailscale** for the external Mac Mini worker and authorized operator/CLI access.
  - Do **not** expose the Orchard Controller on `envoy-external` or Cloudflare Tunnel.
- **Rationale**:
  - Follows `home-ops` Principle VIII (Security & Least Privilege) and `AGENTS.md` guidance preferring `ExternalSecret` + 1Password over new `.sops.yaml` files.
  - Keeps the control plane strictly private while matching the existing Tailscale service exposure pattern used by other private apps in `home-ops`.
- **Alternatives considered**:
  - *Public HTTPS via Cloudflare Tunnel + Pomerium*: Adds unnecessary public attack surface for a controller API whose only external client is a single Mac Mini already on the tailnet.
  - *SOPS-encrypted Secret manifests*: Acceptable fallback, but `ExternalSecret` + 1Password is the repo's preferred standard for app secrets.

## Decision 6: State Persistence, Version Pinning & Observability

- **Decision**:
  - Persist Orchard Controller state (`/data`) on a small Longhorn-backed PVC (`1Gi`) with single-replica `Recreate` strategy (avoiding multi-attach conflicts).
  - Pin the `ghcr.io/cirruslabs/orchard` image tag explicitly in `values.yaml` so Renovate manages updates automatically via PRs.
  - Emit structured logs to stdout (collected by existing observability stack) and expose readiness/liveness HTTP probes plus a documented alert/check pattern for worker offline status, active VM count, and queue depth (`FR-010`).
- **Rationale**:
  - Simple, zero external database dependency (SQLite/file store in `/data` is ideal for a single-host homelab orchestrator).
  - Fully compliant with Renovate version management and cluster observability standards.
