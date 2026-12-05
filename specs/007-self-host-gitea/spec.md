# Self-host Gitea and Gitea Actions

Host private Git repositories in the homelab. Users can clone and push over HTTPS and run
workflows on the cluster.

- **FR-001** Deploy Gitea with persistent storage, private HTTPS, local authentication, and Actions enabled.
- **FR-002** Run Gitea jobs in unprivileged Kubernetes pods in a dedicated runner namespace.
- **FR-003** Source administrator and registration credentials from 1Password.
- **FR-004** Document access, registration token rotation, and first-run verification.

## Acceptance

- Argo CD renders Gitea, its private route and storage, and the runner. Built-in resources pass schema validation.
- After sync, a tailnet client can sign in and clone a private repository.
- A private-repo test workflow checks out the expected commit and reports its result to Gitea.
