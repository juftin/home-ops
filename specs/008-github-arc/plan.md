# GitHub Actions Runner Controller implementation plan

- Install the official controller chart in `arc-systems` with `arc-runners` as its watch scope.
- Supply the official scale-set chart as a Kustomize resource the operator can include after
  choosing a GitHub target and provisioning its credentials in 1Password.
- Limit the scale set to one unprivileged runner. Use baseline Pod Security and a Cilium policy
  that permits DNS and public HTTPS for runner pods.

Run `task lint` and `task dev:validate`. Use `task dev:validate:ci` for offline validation.
Render the controller with the scale-set resource enabled to check their relationship. Live
acceptance requires a configured GitHub App installation and a successful workflow run.
