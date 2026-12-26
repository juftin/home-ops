# Rex Setup

[Rex](https://www.superlogical.com/rex) runs a personal Linux terminal server in `rex`. Its
embedded Tailscale node accepts native Rex clients signed in as the enrolled device owner, with no
public route and all pod ingress denied.

## Enroll and connect

1. Enable **MagicDNS** and **HTTPS certificates** in the Tailscale admin console and sign your
   client into the same tailnet.

2. After Argo CD syncs `agent-tools` and `rex`, inspect status:

   ```sh
   kubectl -n rex rollout status deployment/rex
   kubectl -n rex exec deployment/rex -- rex server status
   ```

3. Open the Tailscale login URL printed by `rex server status` (or run
   `kubectl -n rex exec deployment/rex -- rex server tailscale login`) and enroll the device under
   your personal account. Keep the device **untagged** so Rex can identify its owner.

4. Re-run `rex server status` to get the HTTPS URL, add it via **Add Remote Host** in the Rex app,
   or verify from the CLI:

   ```sh
   rex -S https://rex.<tailnet-DNS-suffix> ls
   ```

Verify sessions stay active after closing the client, and confirm files in `/home/node`, the
Tailscale identity, and saved layouts survive a pod replacement.

## Coding Agents and Dotfiles

Shared CLIs (`codex`, `opencode`, `claude`, `agy`, `gh`, `uv`, `specify`) are baked into
`/opt/agent-tools/bin` (see [Coding Agents](ARCHITECTURE.md#coding-agents)). Unlike the other
agents, Rex defaults to `/usr/bin/zsh` and bootstraps
[`juftin/dotfiles`](https://github.com/juftin/dotfiles) into `~/.local/share/dotfiles` (Oh My Zsh,
Oh My Bash, Starship, zoxide, fzf, direnv, and Neovim links). Run `bash -l` for a Bash login shell.

## Storage and Upgrades

- **Storage**: `rex-longhorn` (`20Gi`, `longhorn`) -> `/home/node` (1 non-root replica, `Recreate`,
  `readOnlyRootFilesystem: true`). Holds repositories, credentials, Rex session state, and the
  Tailscale identity under `~/.local/state/rex`. Deleting this PVC requires re-enrollment.

- **Session lifecycle**: Closing a client keeps processes running; pod replacement ends running
  processes, then Rex restores saved layouts and supported resume rules.

- **Upgrades**: Renovate updates `REX_VERSION` and checksums in
  [`docker/rex/Dockerfile`](https://github.com/juftin/home-ops/blob/main/docker/rex/Dockerfile).
  After the container workflow publishes `:latest`, run:

  ```sh
  kubectl -n rex rollout restart deployment/rex
  ```

See upstream [remote access](https://www.superlogical.com/rex/docs/linux/remote-access) and
[session restore](https://www.superlogical.com/rex/docs/features/session-restore) docs.
