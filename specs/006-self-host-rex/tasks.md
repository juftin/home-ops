# Rex tasks

- [x] Verify the upstream stable packages, architectures, and server options.
- [x] Add the Rex workload, persistent storage, and network policy.
- [x] Document enrollment, connection, and recovery in the app setup guide.
- [x] Run lint and offline render validation. Smoke-test the pinned package and verify a server restart preserves the tailnet state, workspace file, and saved session layout.
- [x] Wire the shared agent installer into the Rex deployment and verify login-shell command discovery.
- [x] Verify Renovate's stable APT lookup and checksum refresh for both Rex packages.
- [x] Verify the user-level Bash and Git dotfiles bootstrap on a clean home and on restart.
- [x] Verify default Zsh startup, upstream plugin loading, and the Bash fallback.
- [x] Verify Workspace loads the Rex shortcut and icon.
- [ ] Deploy through Argo CD after review and verify owner-only access, reconnection, and persistence on the tailnet.
