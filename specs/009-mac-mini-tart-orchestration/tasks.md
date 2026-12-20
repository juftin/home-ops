# Tasks: Mac Mini Virtual Machine Orchestration

**Input**: Design documents from `specs/009-mac-mini-tart-orchestration/`
**Prerequisites**: `plan.md` (required), `spec.md` (required), `research.md`, `data-model.md`, `contracts/orchard-and-runner-contracts.md`, `quickstart.md`

**Tests**: No unit test suite is requested (GitOps/infrastructure feature). Validation is performed with `task lint`, `task dev:validate` / `task dev:validate:ci`, and the end-to-end checks in `quickstart.md`.

**Organization**: Tasks are grouped by user story (`US1`, `US2`, `US3`) so each story can be implemented and validated independently.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Which user story this task belongs to (`US1`, `US2`, `US3`)
- Exact repository file paths are included in every task description.

______________________________________________________________________

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Create the `orchard` workload directory and scaffold the Kustomize entry point matching `kubernetes/workloads/apps/echo/` and `kubernetes/workloads/apps/ntfy/`.

- [ ] T001 Create directory `kubernetes/workloads/apps/orchard/` and scaffold `kubernetes/workloads/apps/orchard/kustomization.yaml` using `app-template` Helm chart `oci://ghcr.io/bjw-s-labs/helm` version `5.3.0`, releaseName `orchard`, namespace `orchard`
- [ ] T002 [P] Document the 1Password item `orchard` prerequisite (`ORCHARD_BOOTSTRAP_ADMIN_TOKEN`, optional `GITHUB_APP_ID` / `GITHUB_APP_PRIVATE_KEY` or scoped PAT) in `docs/MAC-MINI-ORCHARD-SETUP.md` (no plaintext secrets committed to Git, per `FR-008`)

______________________________________________________________________

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core secrets, network policy, and persistent storage required before any user story can run.

**⚠️ CRITICAL**: No user story workload deployment can be validated until this phase is complete.

- [ ] T003 Create `kubernetes/workloads/apps/orchard/externalsecret.yaml` syncing `ORCHARD_BOOTSTRAP_ADMIN_TOKEN` from the 1Password `orchard` item into Secret `orchard-secrets` in namespace `orchard` (`FR-008`)
- [ ] T004 [P] Create `kubernetes/workloads/apps/orchard/networkpolicy.yaml` (`CiliumNetworkPolicy`) restricting ingress to the Orchard controller API port to authorized cluster sources and Tailscale proxy pods only (no public Ingress/Cloudflare Tunnel exposure)
- [ ] T005 Wire `./externalsecret.yaml` and `./networkpolicy.yaml` into `kubernetes/workloads/apps/orchard/kustomization.yaml`

**Checkpoint**: Secrets wiring and least-privilege network policy are in place.

______________________________________________________________________

## Phase 3: User Story 1 - Cluster-Orchestrated On-Demand macOS VMs (Priority: P1) 🎯 MVP

**Goal**: Deploy Orchard Controller inside Kubernetes reconciled by ArgoCD and onboard the external Apple Silicon Mac Mini as an outbound-connecting Orchard Worker via `launchd` over Tailscale.

**Independent Test**: Request a clean macOS VM from inside the cluster, verify it transitions `queued` → `starting` → `ready` in under 90s (`SC-001`), delete it and verify cleanup within 2 minutes (`SC-002`), and confirm the worker auto-reconnects after a Mac Mini reboot within 2 minutes (`SC-005`).

- [ ] T006 [US1] Create `kubernetes/workloads/apps/orchard/values.yaml` configuring single-replica `Recreate` deployment of pinned `ghcr.io/cirruslabs/orchard` image tag (Renovate-tracked), Longhorn-backed `1Gi` PVC mounted at `/data`, `ORCHARD_BOOTSTRAP_ADMIN_TOKEN` env from `orchard-secrets`, health probes, stdout logging, and Tailscale-only Service exposure (`FR-001`, `FR-002`, `FR-007`, `FR-010`)
- [ ] T007 [P] [US1] Write Mac Mini host prerequisites (headless power/sleep disabled, auto-restart after power loss, dedicated non-admin macOS user, Tart + Softnet + Orchard CLI install, Tailscale join, SSD sizing for 1–2 base images + 2 clones) in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-012`)
- [ ] T008 [US1] Add the `launchd` plist template (`/Library/LaunchDaemons/org.cirruslabs.orchard.worker.plist`) with `RunAtLoad=true`, `KeepAlive=true`, `--labels arch=arm64,os=macos,pool=mac-mini`, hard cap of `2` concurrent macOS VMs, and outbound-only controller Tailscale URL to `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-002`, `FR-004`, `SC-005`)
- [ ] T009 [US1] Document base image caching (`tart pull`), worker status/queue inspection commands, and orphan VM cleanup/recovery steps in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-003`, `FR-010`, `FR-011`)
- [ ] T010 [US1] Validate Story 1 manifests offline with `task lint` and `task dev:validate` (or `task dev:validate:ci`) and verify ArgoCD auto-discovers `orchard` at sync wave `3`

**Checkpoint**: User Story 1 (MVP) is deployable and independently verifiable.

______________________________________________________________________

## Phase 4: User Story 2 - Disposable macOS Sandboxes for Agent & Workspace Apps (Priority: P2)

**Goal**: Enable authorized cluster-hosted agent/workspace tools (`openclaw`, `herdr`, `t3code`, `workspace`) to request isolated, disposable macOS VMs with Softnet outbound-internet-only networking and shared FIFO queueing.

**Independent Test**: Request a sandbox VM using `softnet` mode, verify outbound internet works while host/LAN/cluster access is blocked (`FR-006`), verify a 3rd concurrent request queues cleanly (`SC-004`), confirm marker files do not persist across clones, and verify host filesystem is untouched.

- [ ] T011 [US2] Update `kubernetes/workloads/apps/orchard/networkpolicy.yaml` to explicitly allow ingress from authorized agent/workspace namespaces (`openclaw`, `herdr`, `t3code`, `workspace`) to the Orchard controller API port only
- [ ] T012 [P] [US2] Document the Softnet (`--net-softnet`) default network isolation profile, sandbox VM request/SSH/optional-VNC usage example, TTL enforcement (`ttl_seconds`), and opt-in allowlist procedure for future internal endpoints in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-005`, `FR-006`, `FR-011`)
- [ ] T013 [US2] Document the FIFO contention behavior across the `2` concurrent macOS VM slots and how to verify queue/slot status in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-004`, `FR-005`, `SC-004`)
- [ ] T014 [US2] Re-run `task lint` and `task dev:validate` after updating `kubernetes/workloads/apps/orchard/networkpolicy.yaml`

**Checkpoint**: User Story 2 sandbox access and Softnet isolation are configured and documented.

______________________________________________________________________

## Phase 5: User Story 3 - Self-Hosted Ephemeral macOS GitHub Actions Runners (Priority: P3)

**Goal**: Support single-use, ephemeral macOS GitHub Actions runner VMs scoped to an explicitly configured allowlist of trusted repositories, using short-lived JIT tokens and automatic teardown on completion/failure/cancellation.

**Independent Test**: Trigger a test workflow targeting `runs-on: [self-hosted, macOS, ARM64, tart]` on an allowlisted repository, verify job completes on a fresh VM, confirm VM teardown within 2 minutes (`SC-002`), verify second job sees zero leftover state (`SC-003`), and confirm non-allowlisted repos are rejected (`FR-009`).

- [ ] T015 [US3] Create toggleable `kubernetes/workloads/apps/orchard/runner-configmap.yaml` containing the non-secret trusted repository allowlist (`owner/repo` entries), runner labels (`self-hosted`, `macOS`, `ARM64`, `tart`), `ephemeral: true`, default `network_mode: softnet`, and `ttl_seconds` constraint (`FR-006`, `FR-009`, `FR-011`)
- [ ] T016 [P] [US3] Document optional GitHub App / scoped PAT credential keys (`GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY` or PAT) and repository workflow settings blocking forked/untrusted PRs in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-008`, `FR-009`)
- [ ] T017 [US3] Wire `./runner-configmap.yaml` as an independently toggleable entry in `kubernetes/workloads/apps/orchard/kustomization.yaml` (Constitution Principle IV: Stories 1 & 2 work even if Story 3 is disabled)
- [ ] T018 [US3] Document the ephemeral runner lifecycle (JIT config minting, base image with `actions-runner`, `--ephemeral` execution, mandatory cleanup on success/failure/cancel/timeout) and a sample workflow snippet in `docs/MAC-MINI-ORCHARD-SETUP.md` (`FR-003`, `FR-011`, `SC-003`)
- [ ] T019 [US3] Re-run `task lint` and `task dev:validate` to verify Story 3 manifests render cleanly

**Checkpoint**: All three user stories are implemented, isolated, and validated offline.

______________________________________________________________________

## Phase 6: Polish & Cross-Cutting Concerns

**Purpose**: Repository documentation updates, final validation, and live cluster rollout verification.

- [ ] T020 [P] Add `orchard` to the `## Apps` / `## Components` section in `README.md` with a link to `docs/MAC-MINI-ORCHARD-SETUP.md`
- [ ] T021 [P] Add the `orchard` namespace and external Mac Mini worker note to `docs/ARCHITECTURE.md`
- [ ] T022 Run final `task lint` and `task dev:validate` (or `task dev:validate:ci`) until clean across all modified files
- [ ] T023 Execute live branch test (`task dev:start`), verify Scenarios 2–4 from `specs/009-mac-mini-tart-orchestration/quickstart.md`, and always run `task dev:stop` to restore ArgoCD refs to `main`

______________________________________________________________________

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1 (Setup)** → no dependencies; start immediately.
- **Phase 2 (Foundational)** → depends on Phase 1; blocks all user story deployment.
- **Phase 3 (`US1` — MVP)** → depends on Phase 2.
- **Phase 4 (`US2` — Agent Sandboxes)** → depends on `US1` (`values.yaml` + worker setup).
- **Phase 5 (`US3` — Ephemeral GHA Runners)** → depends on `US1` (can proceed in parallel with `US2` except for shared `docs/MAC-MINI-ORCHARD-SETUP.md` edits).
- **Phase 6 (Polish)** → depends on completed stories.

### Parallel Opportunities

- `T002` can run in parallel with `T001`.
- `T004` (`networkpolicy.yaml`) can run in parallel with `T003` (`externalsecret.yaml`).
- `T007` (host docs) can run in parallel with `T006` (`values.yaml`).
- `T012` (Softnet docs) can run in parallel with `T011` (`networkpolicy.yaml` update).
- `T016` (GitHub auth docs) can run in parallel with `T015` (`runner-configmap.yaml`).
- `T020` (`README.md`) and `T021` (`docs/ARCHITECTURE.md`) can run in parallel.

### Implementation Strategy (MVP First)

1. Complete **Phase 1 + Phase 2 + Phase 3 (`US1`)** and validate with `quickstart.md` Scenario 2.
2. Add **Phase 4 (`US2`)** network allowlisting and Softnet sandbox docs; validate Scenario 3.
3. Add **Phase 5 (`US3`)** toggleable runner ConfigMap and ephemeral GHA docs; validate Scenario 4.
4. Finish **Phase 6 (Polish)**, open/update PR, and clean up branch testing with `task dev:stop`.
