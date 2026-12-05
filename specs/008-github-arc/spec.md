# GitHub Actions Runner Controller

Enable the homelab operator to register an optional self-hosted runner scale set for a selected
GitHub.com repository or organization.

- **FR-001** Install GitHub Actions Runner Controller and scope it to a dedicated runner namespace.
- **FR-002** Provide an opt-in scale set that uses a GitHub App credential from 1Password.
- **FR-003** Give runner pods outbound HTTPS access and isolate them from the homelab network.
- **FR-004** Document scale-set activation and verification.

## Acceptance

- The default Argo CD render installs the controller and CRDs. The scale set renders when included.
- An activated scale set starts an ephemeral runner on demand and scales back to zero after the job.
