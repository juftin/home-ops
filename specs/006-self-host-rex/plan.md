# Rex implementation plan

- Add an Argo CD-discovered `apps/rex` Kustomization using the existing app-template chart. Install the official Debian package in an unprivileged init container and verify its architecture-specific SHA-256 before extraction.
- Run one foreground personal server with `Recreate`, a local Unix socket, and embedded Tailscale. Store the user's home on a node-local PVC. Probe the Unix socket independently of tailnet enrollment.
- Mount the shared `agent-tools` ConfigMap in an init container and install into the same persistent home Rex uses. Keep the tools on the path in Bash and Zsh sessions.
- Create the Rex namespace ahead of the installer ConfigMap in the same `agent-tools` sync. Protect the namespace from installer app pruning and deletion.
- Extract Zsh and its completion files from the base image's Debian APT repositories into the runtime volume. Use the extracted Zsh in the Rex account's login-shell entry.
- Use `juftin/dotfiles` for Rex's agent configuration. Initialize the Bash and Zsh submodules and link the upstream shell and Git files from the same checkout as the unprivileged Rex user.
- Use Renovate's Debian datasource for Superlogical's stable APT repository. Extend the existing checksum refresh task to read both architecture indexes before updating the installer.
- Apply the coding-agent network restrictions. Allow cluster DNS and public web and SSH egress. Embedded Tailscale can reach clients through its HTTPS relays with these rules.
- Add the native-client connection guide to Workspace as a direct link with an opaque UUID and Rex's published icon.
- Document first-time owner enrollment and the live connection and persistence checks. Validate package startup locally and use the repository's lint and render tasks before review.
