# Self-host Rex

## User story

A homelab operator opens a persistent Linux terminal session from a Rex client on their tailnet and reconnects to the same session after closing the client.

## Requirements

- Argo CD deploys one Rex server into the `rex` namespace.
- Rex uses its embedded Tailscale listener. Only the account that enrolls the device can connect, subject to tailnet policy.
- The server keeps the user's files, saved Rex sessions, and device identity on persistent storage.
- Rex sessions can use the shared coding agents and tools from the persistent home directory.
- Rex defaults to Zsh and bootstraps the Zsh, Bash, Git, and agent configuration from `juftin/dotfiles` in its persistent home. Existing user configuration files are preserved.
- Renovate proposes stable Rex upgrades with matching checksums for amd64 and arm64.
- Workspace includes a Rex tile that opens the connection guide for the native client.
- The workload runs unprivileged and has no cluster credentials. CoreDNS is the only reachable cluster service. LAN access is blocked.

## Acceptance

- Offline render validation passes and the pinned Linux package starts and accepts a local Rex connection.
- A Rex login shell can find the installed coding agents. Renovate looks up the stable release and resolves both package checksums when updating the version.
- A default Rex session loads Oh My Zsh, completion, upstream plugins, and the shared tools. An explicit Bash login still loads its own configuration. Re-running the bootstrap preserves existing configuration files.
- After deployment and Tailscale enrollment, the owner can open a shell and reconnect from a Rex client. A client signed in as another tailnet user is refused.
- A pod replacement retains a test file, the Tailscale identity, and Rex's saved session layout.
- The Workspace Rex tile loads its icon and opens the guide in a new tab.
