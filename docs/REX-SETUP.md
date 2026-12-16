# Rex Setup

Rex runs as a personal Linux terminal server in the `rex` namespace. Its embedded Tailscale node
accepts Rex clients signed in as the device owner, subject to tailnet access rules.

## Enroll and connect

1. Enable MagicDNS and HTTPS certificates in the Tailscale admin console. Sign your client device
   in to the tailnet with the Tailscale account you will use to enroll Rex.

2. After Argo CD syncs the `agent-tools` and `rex` applications, run the following commands.

   ```bash
   kubectl -n rex rollout status deployment/rex
   kubectl -n rex exec deployment/rex -- rex server status
   ```

3. Open the Tailscale sign-in link shown in the status and enroll the device under your personal
   account. If the link is missing or expired, run
   `kubectl -n rex exec deployment/rex -- rex server tailscale login` to request one.
   Keep the device untagged so Rex can identify its owner.

4. Run `rex server status` in the pod again to get its HTTPS address. On a device connected to your
   tailnet, use **Add Remote Host** in Rex and enter that address. From a Rex CLI client, verify the
   connection with `rex -S https://rex.<tailnet-DNS-suffix> ls`, using the address from status.

Open a shell and reconnect after closing the client to confirm the session stays active. To verify
storage, create a file under `/home/node`, then check that the file, tailnet address, and saved
session layout survive a pod replacement.

## Coding agents

Codex, OpenCode, Claude Code, Antigravity, GitHub CLI, uv, and Spec Kit are baked into `/opt/agent-tools/bin`
inside the custom `ghcr.io/juftin/home-ops/rex` image. Both Zsh and Bash sessions can use these
commands directly. The `agent-tools` Argo CD application creates the `rex` namespace before syncing
its dotfiles-sync ConfigMap. Argo CD retains the namespace and its data if the shared ConfigMap is
removed. Authenticate each provider from a Rex terminal before running it. The credentials stay in
Rex's persistent home.

## Dotfiles

Rex opens new terminals in Zsh by default. Run `bash -l` to switch to a Bash login shell.
Zsh is installed from Debian packages. Starship, zoxide, and fzf are installed by mise using
`docker/agent-tools/mise.toml`.

The dotfiles bootstrap checks out `juftin/dotfiles` in `~/.local/share/dotfiles` and runs its
full bootstrap. It initializes Oh My Zsh, the three upstream Zsh plugin submodules, and
Oh My Bash. It links the upstream shell, Git, Starship, direnv, and Neovim configuration
into the persistent home. The upstream bootstrap backs up existing configuration files before linking.
See [upstream installation](https://juftin.com/dotfiles/dotfiles/installation/).

## Storage and upgrades

- Put repositories, configuration, and user-installed tools in `/home/node`. The
  node-local PVC also holds Rex's session data and Tailscale identity under `~/.local/state/rex`.
  Deleting that volume requires a new device enrollment.
- Closing a client keeps processes running. Replacing the pod ends the running processes.
  Rex restores the saved layout and can restart supported programs using its resume rules.
- Renovate tracks Superlogical's stable APT repository and updates the version and both
  architecture checksums in [docker/rex/Dockerfile](https://github.com/juftin/home-ops/blob/main/docker/rex/Dockerfile).
  After an upgrade PR merges and the container workflow publishes the new image, restart the
  deployment (`kubectl -n rex rollout restart deployment/rex`) to pick up the new `:latest` image
  while reusing the PVC.

See the official [remote access](https://www.superlogical.com/rex/docs/linux/remote-access)
and [session restore](https://www.superlogical.com/rex/docs/features/session-restore) docs.
