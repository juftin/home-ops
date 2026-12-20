# Implementation Plan: Mac Mini Virtual Machine Orchestration

**Branch**: `009-mac-mini-tart-orchestration` | **Date**: 2026-12-19 | **Spec**: [spec.md](spec.md)
**Input**: Feature specification from `specs/009-mac-mini-tart-orchestration/spec.md`

## Summary

Expose the external Apple Silicon Mac Mini as a cluster-orchestrated macOS VM compute resource and ephemeral GitHub Actions runner pool by deploying **Orchard Controller** inside Kubernetes (`kubernetes/workloads/apps/orchard/`), running **Orchard Worker** natively on the Mac Mini via `launchd` dialing outbound over **Tailscale**, enforcing **Softnet** outbound-only network isolation on every ephemeral Tart VM, and using a **shared FIFO queue** across the Apple Silicon 2-VM concurrency limit. Ephemeral single-use GitHub Actions runners serve an explicitly allowlisted set of trusted repositories using short-lived JIT tokens.

## Technical Context

**Language/Version**: Declarative Kubernetes YAML / Helm (`app-template` `5.3.0`) + Kustomize, macOS `launchd` plist XML, minimal shell scripts for Mac Mini bootstrap/runner launch
**Primary Dependencies**:

- `ghcr.io/cirruslabs/orchard` (Controller in K8s + Worker CLI on macOS)
- Tart + Softnet (`cirruslabs/cli/tart`, `cirruslabs/cli/softnet`) on Apple Silicon macOS
- Existing `home-ops` infrastructure: ArgoCD (`ApplicationSet`), External Secrets Operator + 1Password, Tailscale operator, Longhorn PVC, Cilium `NetworkPolicy`, Renovate
  **Storage**: Single Longhorn-backed PVC (`1Gi`) mounted at `/data` for Orchard Controller state; APFS copy-on-write clone storage locally on the Mac Mini SSD for cached OCI base images and up to 2 ephemeral clones
  **Testing**: `task lint` (`yamlfmt`, `mdformat`, `actionlint`, `shellcheck`), `task dev:validate` / `task dev:validate:ci` (Kustomize + Helm render + strict Kubeconform), live validation per [quickstart.md](quickstart.md)
  **Target Platform**: Bare-metal Talos Linux Kubernetes cluster (control plane) + Apple Silicon macOS Mac Mini (external worker host)
  **Project Type**: GitOps infrastructure workload + host setup documentation/templates
  **Performance Goals**: VM ready in \<90s from locally cached base image (`SC-001`); cleanup within 2 minutes (`SC-002`); worker auto-reconnect within 2 minutes (`SC-005`)
  **Constraints**: Hard cap of 2 concurrent macOS VMs per physical Apple Silicon host (`FR-004`); outbound-only worker connection (`FR-002`); Softnet outbound-internet-only default for VMs (`FR-006`); zero plaintext secrets in Git (`FR-008`)
  **Scale/Scope**: Single Mac Mini worker host, 2 concurrent macOS VM slots shared FIFO between agent/workspace sandboxes and ephemeral GHA runners, explicit trusted repository allowlist

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle                                      | Status | Notes                                                                                                                                                                                                                                                                    |
| ---------------------------------------------- | ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| I. GitOps & Declarative Infrastructure         | PASS   | Controller, secrets wiring, Tailscale exposure, and network policy live in `kubernetes/workloads/apps/orchard/` and reconcile automatically via ArgoCD `ApplicationSet`.                                                                                                 |
| II. Infrastructure-as-Code & Reproducibility   | PASS   | Mac Mini setup (`launchd` plist template, Tart/Softnet prerequisites, base image caching, recovery) is fully documented in `docs/MAC-MINI-ORCHARD-SETUP.md`.                                                                                                             |
| III. Template & Bootstrappability              | PASS   | Configurable values (image tag, controller URL, repo allowlist, resource limits) are documented and isolated from secrets.                                                                                                                                               |
| IV. Modular Architecture                       | PASS   | Self-contained in `kubernetes/workloads/apps/orchard/` with GHA runner integration independently toggleable; removing it does not affect other apps.                                                                                                                     |
| V. Code Quality, Readability & Design Patterns | PASS   | Reuses `app-template` `5.3.0` pattern from `kubernetes/workloads/apps/echo/`; minimal moving parts (no custom operators or priority proxies).                                                                                                                            |
| VI. DRY Principles                             | PASS   | Reuses existing `app-template`, `ExternalSecret` + 1Password, Tailscale exposure, and Renovate tracking.                                                                                                                                                                 |
| VII. Observability & Failure Transparency      | PASS   | Controller emits stdout logs, Kubernetes health probes, and documented status checks for worker connectivity, active VMs, and queue depth.                                                                                                                               |
| VIII. Security & Least Privilege               | PASS   | No public Ingress/Cloudflare Tunnel exposure; Tailscale-only worker access; `CiliumNetworkPolicy` restricts in-cluster access; Softnet blocks LAN/host/cluster access from ephemeral VMs; secrets via 1Password/`ExternalSecret`; trusted repo allowlist excludes forks. |
| IX. Testing & Validation                       | PASS   | Validated with `task lint`, `task dev:validate` / `task dev:validate:ci`, and end-to-end checks in `quickstart.md`.                                                                                                                                                      |

**Post-Design Re-Check**: All 9 constitution gates pass with zero violations. No Complexity Tracking exceptions required.

## Project Structure

### Documentation (this feature)

```text
specs/009-mac-mini-tart-orchestration/
├── spec.md                                      # Feature specification
├── plan.md                                      # This file (/speckit-plan output)
├── research.md                                  # Phase 0 architectural decisions
├── data-model.md                                # Phase 1 entity & state model
├── quickstart.md                                # Phase 1 validation guide
├── contracts/
│   └── orchard-and-runner-contracts.md          # Phase 1 service, worker, runner, secret contracts
├── checklists/
│   └── requirements.md                          # Spec quality checklist (complete)
└── tasks.md                                     # Phase 2 output (/speckit-tasks — not yet created)
```

### Repository Paths (to be created/updated during implementation)

```text
kubernetes/workloads/apps/orchard/
├── kustomization.yaml          # app-template 5.3.0 Helm chart + static resources
├── values.yaml                 # Pinned ghcr.io/cirruslabs/orchard image, PVC, probes, Tailscale service
├── externalsecret.yaml         # ExternalSecret sourcing ORCHARD_BOOTSTRAP_ADMIN_TOKEN (+ optional GHA creds)
├── networkpolicy.yaml          # CiliumNetworkPolicy restricting ingress to controller API
└── runner-configmap.yaml       # Non-secret repo allowlist & runner defaults (toggleable for Story 3)

docs/
├── MAC-MINI-ORCHARD-SETUP.md   # Host prerequisites, launchd plist, Softnet, base image caching, recovery
├── ARCHITECTURE.md             # Add orchard namespace & external Mac Mini worker note
└── ...

README.md                       # Add Orchard to ## Apps / ## Components section
```

**Structure Decision**: Follow the exact `home-ops` app layout under `kubernetes/workloads/apps/<app-name>/` so `kubernetes/argocd/applicationset.yaml` automatically discovers it in namespace `orchard` at sync wave `3` with no ApplicationSet changes required. Keep Mac Mini host setup self-contained in `docs/MAC-MINI-ORCHARD-SETUP.md` (with inline `launchd` plist and bootstrap templates) to avoid cluttering the cluster manifest tree.

## Complexity Tracking

No constitution violations to justify.
