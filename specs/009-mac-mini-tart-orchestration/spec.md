# Feature Specification: Mac Mini Virtual Machine Orchestration

**Feature Branch**: `009-mac-mini-tart-orchestration`
**Created**: 2026-12-19
**Status**: Draft
**Input**: User description: "Use my mac-mini as a runner / compute resource to be orchestrated by my cluster and as a GHA runner (1,2,3)"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Cluster-Orchestrated On-Demand macOS VMs (Priority: P1)

As a homelab operator, I want the cluster to orchestrate ephemeral macOS virtual machines hosted on my external Mac Mini so that workloads and automation running inside the cluster can request, use, and discard clean macOS environments on demand without manually managing the Mac Mini.

**Why this priority**: This is the foundational capability that makes the Mac Mini a managed compute resource for the cluster and underpins both agent sandboxes and ephemeral CI runners.

**Independent Test**: Submit a VM creation request from inside the cluster, verify a clean macOS VM boots and becomes reachable over the private network, verify its lifecycle state is visible, and delete it to confirm resources on the Mac Mini are reclaimed.

**Acceptance Scenarios**:

1. **Given** the Mac Mini host is online and registered with the cluster-side orchestrator, **When** an authorized workload requests a new macOS VM from a named base image, **Then** the Mac Mini clones and starts an isolated VM and reports it as ready with connection details.
2. **Given** a running ephemeral VM is no longer needed, **When** the requester deletes the VM (or its lease expires), **Then** the VM is terminated, its temporary disk state is removed, and the capacity slot is freed for subsequent requests.
3. **Given** the Mac Mini reboots or experiences a temporary network interruption, **When** it returns online, **Then** it automatically re-registers with the orchestrator without manual intervention and reports its current capacity and health.

______________________________________________________________________

### User Story 2 - Disposable macOS Sandboxes for Agent & Workspace Apps (Priority: P2)

As a user of cluster-hosted coding agents and workspace tools, I want agents to be able to obtain a clean, disposable macOS sandbox with remote access (command-line and optional graphical access) so they can perform macOS-specific tasks (browser testing, native builds, OS automation) without risking the host Mac Mini or leaving persistent state behind.

**Why this priority**: Directly enables existing cluster-hosted agent/workspace tools to execute macOS-only tasks safely and repeatably, building directly on Story 1's orchestration layer.

**Independent Test**: From a workspace or agent environment, request a disposable macOS VM, execute a macOS-specific verification command over remote shell, confirm the Mac Mini host filesystem is untouched, and destroy the VM.

**Acceptance Scenarios**:

1. **Given** an authorized agent or workspace user needs a macOS environment, **When** it requests a sandbox VM, **Then** it receives credentials/endpoint information to access the isolated VM without sharing access to the Mac Mini host operating system.
2. **Given** a sandbox VM finishes its task or hits its maximum lifetime, **When** teardown runs, **Then** all session artifacts and modifications are discarded so the next sandbox starts from a clean base state.
3. **Given** the Mac Mini is already running its maximum allowed number of concurrent macOS VMs, **When** another sandbox request arrives, **Then** the request is clearly queued or rejected with an actionable status rather than failing silently.

______________________________________________________________________

### User Story 3 - Self-Hosted Ephemeral macOS GitHub Actions Runners (Priority: P3)

As a repository maintainer, I want GitHub Actions workflows that target macOS to execute on ephemeral virtual machines on my Mac Mini so that CI jobs run in a fresh, reproducible macOS environment with zero leftover state or build artifacts between runs.

**Why this priority**: Eliminates dependency on paid hosted macOS runner minutes and guarantees clean builds by provisioning a fresh VM per job.

**Independent Test**: Trigger a test GitHub Actions workflow targeting the macOS runner label, verify a fresh ephemeral VM handles the job to completion, confirm the VM is destroyed immediately after the job finishes, and verify a second job starts with no files left over from the first job.

**Acceptance Scenarios**:

1. **Given** a GitHub Actions job is queued with the configured macOS runner label, **When** a VM slot is available on the Mac Mini, **Then** a new ephemeral macOS VM is provisioned, registers as a single-use runner, executes the job, and is destroyed upon completion.
2. **Given** a job fails, times out, or is canceled mid-run, **When** the job terminates, **Then** the VM is still cleaned up and its slot is returned to the available pool.
3. **Given** two jobs are triggered simultaneously while only two macOS VM slots exist on the host, **When** both are pending, **Then** jobs execute without exceeding the platform concurrency limit and queued jobs start automatically as slots free up.

______________________________________________________________________

### Edge Cases

- What happens when a VM request arrives while the Mac Mini host is offline, asleep, or disconnected from the private network?
- How does the system behave when the maximum concurrent macOS VM limit (2 simultaneous VMs per physical Apple Silicon host) is reached and both CI jobs and agent sandbox requests are waiting?
- What happens if a VM crashes, hangs during boot, or exceeds its maximum lease duration?
- How does the host handle low disk space caused by cached base images or orphaned ephemeral VM clones?
- What happens when a runner job is canceled or times out before the runner cleanly deregisters?
- How does the system behave when untrusted or external pull requests trigger workflows targeting self-hosted runners?

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The system MUST allow the cluster to orchestrate the lifecycle (create, inspect status, connect, and destroy) of ephemeral virtual machines running on the external Mac Mini host.
- **FR-002**: The Mac Mini worker component MUST initiate outbound connections to the cluster-side orchestrator over a private encrypted network without requiring inbound ports opened on the Mac Mini's public or LAN interface.
- **FR-003**: Every ephemeral VM MUST be cloned from an immutable, versioned base image and MUST be completely destroyed (disk and state removed) when released or when its job completes.
- **FR-004**: The system MUST enforce the Apple Silicon platform limit of at most 2 concurrent macOS VMs per physical Mac Mini host.
- **FR-005**: The system MUST handle contention between CI runner jobs and agent/workspace sandbox requests using a shared FIFO queue (first come, first served), allowing either workload type to use up to both available macOS VM slots when idle.
- **FR-006**: The system MUST enforce network isolation for disposable macOS VMs so that workloads running inside a VM have outbound internet access only and cannot reach the Mac Mini host, local LAN, or cluster resources by default (with any future internal cluster endpoint access added only via an explicit, opt-in allowlist).
- **FR-007**: The cluster-side orchestrator, configuration, and access policies MUST be declaratively managed via version control and reconciled automatically, with the entire capability able to be enabled or disabled independently without affecting unrelated cluster workloads.
- **FR-008**: All credentials, registration tokens, and access keys required for orchestrator communication, VM access, and CI runner registration MUST be managed through existing secret-management workflows and MUST NEVER be stored in plaintext in version control.
- **FR-009**: The system MUST support self-hosted ephemeral GitHub Actions runners scoped to an explicitly configured allowlist of trusted repositories, excluding forked and untrusted pull requests by default.
- **FR-010**: The system MUST surface health, host connectivity, active VM count, queue depth, and failure events through observable signals (logs, status endpoints, or alerts) so silent failures do not occur.
- **FR-011**: The system MUST automatically enforce a maximum lifetime (TTL) on ephemeral VMs and clean up orphaned VMs after timeouts, cancellations, or host restarts.
- **FR-012**: The system MUST include self-contained setup and recovery documentation covering Mac Mini host prerequisites (power, sleep, auto-restart, disk maintenance) and how to onboard or decommission a worker.

### Key Entities

- **Worker Host**: The physical Apple Silicon Mac Mini providing compute, storage, and macOS virtualization capacity (max 2 concurrent macOS VMs), tracked by online status, available capacity, and cached base images.
- **Base Image**: An immutable, versioned macOS VM template used to spawn clean ephemeral environments rapidly without modifying the source image.
- **Ephemeral VM (Lease)**: A temporary virtual machine instance cloned from a base image with an owner (CI job, agent sandbox, or operator), creation time, maximum lifetime (TTL), lifecycle state, and connection details.
- **Runner Registration**: A single-use credential binding an ephemeral VM to a GitHub Actions runner queue for exactly one job execution before revocation and teardown.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: An authorized cluster workload can request a clean macOS VM and reach a ready state in under 90 seconds from a locally cached base image.
- **SC-002**: 100% of completed, failed, canceled, or expired VMs are destroyed and their temporary disk space reclaimed within 2 minutes of termination, with zero orphaned VMs surviving a full Mac Mini restart.
- **SC-003**: A GitHub Actions macOS job executes end-to-end on a fresh ephemeral VM and a subsequent job observes zero leftover files or state from the previous run.
- **SC-004**: Concurrent workload requests never exceed the 2 macOS VM limit on the Mac Mini host; excess requests queue or fail gracefully with clear status visibility within 5 seconds.
- **SC-005**: The Mac Mini automatically reconnects and resumes accepting work within 2 minutes of regaining power or network connectivity, with no manual operator steps required.
- **SC-006**: All cluster-side components can be enabled, disabled, and verified through automated declarative checks without leaving orphaned resources in unrelated namespaces.

## Assumptions

- The Mac Mini is an Apple Silicon host running a supported macOS release and stays powered on continuously (headless, sleep disabled, auto-restart after power loss configured).
- The Mac Mini remains outside the Linux-based cluster operating system and connects to the cluster over the existing private mesh network rather than joining as a cluster node.
- Existing cluster GitOps reconciliation, secret management, private mesh networking, and SSO/gateway access patterns are reused rather than introducing parallel infrastructure.
- Local disk capacity on the Mac Mini is sufficient for at least 1–2 cached macOS base images plus 2 concurrent copy-on-write ephemeral clones.
- Graphical (VNC/screen-sharing) access to sandbox VMs is optional and, if enabled, restricted to authorized users over private network or SSO-gated access.
- Forked/external untrusted pull requests are NOT permitted to execute on self-hosted macOS runners by default.
