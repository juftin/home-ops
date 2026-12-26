# Interface Contracts: Orchard Controller, Worker & GHA Runner

**Feature**: `009-mac-mini-tart-orchestration`
**Date**: 2026-12-19

## 1. Orchard Controller Service Endpoints

| Surface          | Endpoint                                                        | Exposure                                           | Auth                                                                | Purpose                                                                            |
| ---------------- | --------------------------------------------------------------- | -------------------------------------------------- | ------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| In-cluster API   | `http://orchard.orchard.svc.cluster.local:<port>`               | ClusterIP (CiliumNetworkPolicy restricted)         | Orchard service account / API token                                 | Cluster pods (agent/workspace tools, CI runner launcher) request and manage VMs    |
| Private Mesh API | Tailscale Service / hostname (e.g., `orchard.<tailnet>.ts.net`) | Tailscale tailnet only (NOT public Ingress/Tunnel) | Worker bootstrap token (registration) + rotating worker/admin token | Mac Mini Orchard Worker outbound registration, heartbeats, and operator CLI access |
| Health probes    | `/healthz` or TCP port check                                    | In-cluster kubelet only                            | None                                                                | Kubernetes liveness/readiness checks                                               |

## 2. Orchard Worker Registration Contract (Mac Mini -> Cluster)

Executed on the Mac Mini via `launchd`:

```text
orchard worker run \
  --user <dedicated-macos-runner-user> \
  --bootstrap-token <from-1password-env> \
  --labels arch=arm64,os=macos,pool=mac-mini \
  <controller-tailscale-url>
```

**Contract guarantees**:

- Outbound connection only (`FR-002`); zero inbound firewall rules required on the Mac Mini.
- Automatically reconnects after reboot or network drop (`RunAtLoad=true`, `KeepAlive=true`).
- Hard-caps macOS VM concurrency at `2`.
- Launches every ephemeral VM with Softnet isolation (`--net-softnet`).

## 3. Agent / Workspace Sandbox Request Contract

Any authorized cluster workload (e.g., `openclaw`, `herdr`, `t3code`, `workspace`) interacts with Orchard via its REST API or `orchard` CLI:

- **Create sandbox VM**: Specify `name`, `image` (pinned sandbox base image), `resources` (CPU/memory within host limits), `network` (`softnet`), and `labels` (`os=macos,pool=mac-mini`).
- **Wait for ready**: Poll VM status until `ready`, receiving endpoint/connection details (isolated from host macOS filesystem).
- **Execute & destroy**: Run commands over SSH (or optional gated VNC), then delete the VM via API/CLI. If the client crashes or abandons the VM, TTL enforcement guarantees cleanup.

## 4. Ephemeral GitHub Actions Runner Contract

- **Workflow trigger**: Repository workflow targets `runs-on: [self-hosted, macOS, ARM64, tart]`.
- **Repository allowlist**: Runner registration is only issued for repositories explicitly listed in configuration (`FR-009`).
- **Single-use lifecycle**:
  1. Generate a short-lived JIT runner config via GitHub API for the allowed repository.
  2. Create an ephemeral Orchard VM from the pinned `gha-runner` base image, passing the JIT config securely at runtime.
  3. Runner executes exactly one job (`--ephemeral`) inside the Softnet-isolated VM.
  4. On job completion, failure, cancellation, or TTL expiration, delete the Orchard VM and reclaim disk space.

## 5. Secrets Contract (1Password -> `ExternalSecret`)

1Password item (e.g., `orchard`) supplies:

| Secret Key                                                 | Consumed By                                                       | Purpose                                                              |
| ---------------------------------------------------------- | ----------------------------------------------------------------- | -------------------------------------------------------------------- |
| `ORCHARD_BOOTSTRAP_ADMIN_TOKEN`                            | Orchard Controller (`ExternalSecret`) & Mac Mini worker bootstrap | Initial admin API auth and worker registration                       |
| `GITHUB_APP_ID` / `GITHUB_APP_PRIVATE_KEY` (or scoped PAT) | Ephemeral runner launcher (when Story 3 is enabled)               | Minting short-lived JIT runner tokens strictly for allowlisted repos |

No secret values may appear in plaintext in Git (`FR-008`).

## 6. Configuration Toggles

To satisfy Constitution Principle IV (Modular Architecture):

- **Controller enable/disable**: Removing or disabling `kubernetes/workloads/apps/orchard/` removes the entire control plane cleanly without touching unrelated namespaces.
- **GHA runner pool toggle**: Runner launcher configuration lives separately from core Orchard controller values so Stories 1 & 2 can run independently before Story 3 is activated.
- **Repository allowlist**: Declared explicitly as a list in non-secret configuration (`values.yaml`/ConfigMap).
