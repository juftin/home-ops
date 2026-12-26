# Data Model: Mac Mini Virtual Machine Orchestration

**Feature**: `009-mac-mini-tart-orchestration`
**Date**: 2026-12-19

This feature uses Orchard's controller state (persisted under `/data` on the controller PVC) and declarative Kubernetes configuration rather than custom application database tables. The logical entities below map the specification's Key Entities to operational state and validation constraints.

## Entities

### 1. Worker Host (`orchard` Worker)

Represents the physical Apple Silicon Mac Mini registered with the controller.

| Attribute                  | Type              | Constraints / Validation                               | Description                                                |
| -------------------------- | ----------------- | ------------------------------------------------------ | ---------------------------------------------------------- |
| `name`                     | string            | Unique, lowercase DNS-safe (e.g., `mac-mini-1`)        | Stable identifier for the physical host                    |
| `labels`                   | map[string]string | e.g., `arch=arm64`, `os=macos`, `pool=mac-mini`        | Metadata used for scheduling VM requests                   |
| `max_concurrent_macos_vms` | integer           | Hard cap: `2` (Apple `Virtualization.framework` limit) | Maximum simultaneous macOS VMs allowed on the host         |
| `status`                   | enum              | `online`, `offline`, `draining`                        | Current connectivity/health state reported via heartbeat   |
| `last_heartbeat_at`        | timestamp         | Updated continuously while connected                   | Used to detect sleep/network loss                          |
| `cached_images`            | list[string]      | OCI image references                                   | Locally cached Tart base images available for fast cloning |

### 2. Base Image (OCI Tart Template)

Represents an immutable, versioned macOS VM disk image stored in an OCI registry and cached on the Mac Mini.

| Attribute      | Type    | Constraints / Validation                      | Description                            |
| -------------- | ------- | --------------------------------------------- | -------------------------------------- |
| `image_ref`    | string  | Pinned OCI reference (tag or digest)          | Source image for copy-on-write cloning |
| `os_type`      | enum    | `macos` (in scope), `linux` (optional future) | Guest OS family                        |
| `role`         | enum    | `sandbox`, `gha-runner`                       | Intended workload profile              |
| `disk_size_gb` | integer | Must fit with 2 concurrent clones on host SSD | Base template footprint                |

### 3. Ephemeral VM (`Lease`)

Represents a single temporary VM instance cloned from a base image.

| Attribute      | Type      | Constraints / Validation                                            | Description                                        |
| -------------- | --------- | ------------------------------------------------------------------- | -------------------------------------------------- |
| `name`         | string    | Unique per active/recent lease                                      | VM instance name in Orchard and Tart               |
| `image`        | string    | References a Base Image `image_ref`                                 | Immutable template cloned for this VM              |
| `worker`       | string    | Assigned Worker Host `name`                                         | Physical host running the VM                       |
| `owner_type`   | enum      | `ci-runner`, `agent-sandbox`, `operator`                            | Origin of the request                              |
| `network_mode` | enum      | Default: `softnet` (outbound internet only)                         | Enforces `FR-006` isolation                        |
| `ttl_seconds`  | integer   | Required positive integer (e.g., `3600` for sandbox, `3600` for CI) | Maximum lifetime before forced teardown (`FR-011`) |
| `status`       | enum      | `queued`, `starting`, `ready`, `stopping`, `deleted`, `failed`      | Current lifecycle state                            |
| `created_at`   | timestamp | Set at submission                                                   | Used for FIFO ordering and TTL enforcement         |
| `started_at`   | timestamp | Nullable until `ready`                                              | Used to measure boot SLA (`SC-001`)                |
| `deleted_at`   | timestamp | Nullable until teardown completes                                   | Used to audit cleanup SLA (`SC-002`)               |

### 4. Runner Registration (Ephemeral GHA Job Binding)

Represents a single-use binding between an ephemeral VM and one GitHub Actions job.

| Attribute       | Type          | Constraints / Validation                              | Description                                    |
| --------------- | ------------- | ----------------------------------------------------- | ---------------------------------------------- |
| `repository`    | string        | Must exist in configured trusted allowlist (`FR-009`) | Target GitHub repository (`owner/repo`)        |
| `runner_labels` | list[string]  | e.g., `self-hosted`, `macOS`, `ARM64`, `tart`         | Labels matched by workflow `runs-on`           |
| `ephemeral`     | boolean       | Always `true`                                         | Runner deregisters after exactly one job       |
| `jit_config`    | secret string | Short-lived, never logged or persisted in Git         | Single-use GitHub Actions registration payload |
| `vm_name`       | string        | Foreign reference to Ephemeral VM `name`              | Bound VM instance                              |

## State Transitions: Ephemeral VM

```mermaid
stateDiagram-v2
    [*] --> queued: Request submitted
    queued --> starting: FIFO slot acquired (active < 2)
    queued --> deleted: Request canceled
    starting --> ready: VM booted + Softnet active + reachable
    starting --> failed: Boot timeout / image pull error
    ready --> stopping: Release called / job complete / TTL expired
    failed --> stopping: Cleanup triggered
    stopping --> deleted: Tart VM destroyed + disk reclaimed
    deleted --> [*]
```

## Validation Rules

- **Concurrency**: A Worker Host MUST never transition more than `2` macOS VMs into `starting` or `ready` simultaneously (`FR-004`).
- **FIFO ordering**: Among `queued` VMs waiting for a macOS slot, the earliest `created_at` transitions to `starting` first (`FR-005`).
- **Isolation default**: `network_mode` defaults to `softnet` and cannot be widened without an explicit opt-in configuration change (`FR-006`).
- **Allowlist check**: A Runner Registration is rejected if `repository` is not in the configured trusted repository allowlist (`FR-009`).
- **No secrets in Git**: `jit_config`, `ORCHARD_BOOTSTRAP_ADMIN_TOKEN`, and any SSH/VNC credentials are injected at runtime via 1Password/`ExternalSecret` or ephemeral generation (`FR-008`).
