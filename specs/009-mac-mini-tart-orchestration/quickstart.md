# Quickstart Validation Guide: Mac Mini Virtual Machine Orchestration

**Feature**: `009-mac-mini-tart-orchestration`
**Date**: 2026-12-19

This guide defines end-to-end validation steps to verify each user story once implementation is complete. See [contracts/orchard-and-runner-contracts.md](contracts/orchard-and-runner-contracts.md) and [data-model.md](data-model.md) for interface and lifecycle details.

## Prerequisites

- Feature branch in a dedicated git worktree with `task lint` and `task dev:validate` passing.
- Apple Silicon Mac Mini joined to the Tailscale tailnet with:
  - Sleep disabled and auto-restart after power loss enabled.
  - Dedicated non-admin macOS user account for running Tart VMs.
  - Tart, Softnet, and Orchard Worker installed.
  - Sufficient SSD free space for 1–2 cached macOS base images plus 2 concurrent ephemeral clones.
- 1Password item `orchard` populated with `ORCHARD_BOOTSTRAP_ADMIN_TOKEN` (and GitHub credentials when validating Story 3).

## Scenario 1: Offline Manifest Validation (Pre-Deploy)

1. Run `task lint` until clean (no formatting errors).
2. Run `task dev:validate` (or `task dev:validate:ci`) to verify Kustomize + Helm rendering for `kubernetes/workloads/apps/orchard/` and strict Kubeconform checks.
3. **Expected**: Zero render errors, zero plaintext secrets, and valid ArgoCD Application discovery under namespace `orchard`.

## Scenario 2: Story 1 — Cluster-Orchestrated On-Demand macOS VM

1. Deploy via the branch testing workflow (`task dev:start`) or merged PR reconciled by ArgoCD.
2. Confirm the `orchard` pod is `Running` and `Ready`, PVC is bound, and `ExternalSecret` is synced.
3. Confirm the Mac Mini worker connects outbound over Tailscale and reports `online` with `arch=arm64,os=macos,pool=mac-mini` labels.
4. Request a test VM from a cached macOS base image via the Orchard CLI/API.
5. **Expected**:
   - VM transitions `queued` → `starting` → `ready` in under 90 seconds (`SC-001`).
   - Deleting the VM destroys the Tart instance on the Mac Mini and frees the slot within 2 minutes (`SC-002`).
   - Rebooting the Mac Mini causes the worker to automatically reconnect within 2 minutes with no manual action (`SC-005`).

## Scenario 3: Story 2 — Disposable macOS Sandbox & Network Isolation

1. Create a sandbox VM using the `softnet` network mode.
2. Inside the VM, verify:
   - Outbound internet connectivity succeeds (e.g., DNS + HTTPS request to GitHub).
   - Access to the Mac Mini host, local LAN gateway/RFC1918 addresses, and cluster internal endpoints is **blocked** (`FR-006`).
3. Create a temporary marker file inside the VM, destroy the VM, and create a new VM from the same base image.
4. **Expected**: Marker file is absent, Mac Mini host filesystem is untouched, and a 3rd concurrent VM request queues cleanly while 2 VMs are active (`SC-004`).

## Scenario 4: Story 3 — Ephemeral macOS GitHub Actions Runner

1. Trigger a test workflow on an allowlisted repository targeting `runs-on: [self-hosted, macOS, ARM64, tart]`.
2. Confirm a fresh ephemeral VM boots, executes the job, writes a marker file during the job, and exits.
3. Trigger a second identical job immediately after.
4. **Expected**:
   - First job succeeds and its VM is destroyed within 2 minutes (`SC-002`, `SC-003`).
   - Second job observes no marker file or leftover state from the first run (`SC-003`).
   - Canceled/failed jobs also trigger VM teardown and free the slot.
   - Untrusted/non-allowlisted repositories cannot register runners (`FR-009`).

## Cleanup & Rollback

- If using branch testing, **always** run `task dev:stop` to restore ArgoCD refs to `main`.
- To disable the entire capability independently, remove/disable `kubernetes/workloads/apps/orchard/` and unload the Mac Mini `launchd` plist.
