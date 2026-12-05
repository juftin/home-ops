# GitHub Actions Runner Controller

The controller in `arc-systems` watches `arc-runners`. Follow these steps to activate the scale set.

1. Create and install a [GitHub App for ARC](https://docs.github.com/en/actions/how-tos/manage-runners/use-actions-runner-controller/authenticate-to-the-api)
   for the chosen GitHub repository or organization. ARC uses outbound HTTPS and the GitHub App
   webhook can stay disabled.
2. Create an **API Credential** item named `github-arc` in the **homelab** vault. Add
   `github_app_id`, `github_app_installation_id`, and `github_app_private_key`. Store the
   full PEM as the private-key field, with its original line breaks.
3. In the [scale set values](../kubernetes/workloads/arc-systems/github-arc/runner-scale-set/values.yaml),
   set `githubConfigUrl` to the selected `https://github.com/<owner>/<repo>` or
   `https://github.com/<organization>`. Add `./runner-scale-set` to `resources` in the
   [controller Kustomization](../kubernetes/workloads/arc-systems/github-arc/kustomization.yaml).
4. Validate the change and sync `github-arc` through Argo CD. Confirm GitHub lists
   `github-homelab` under **Settings → Actions → Runners**. Run a trusted workflow with
   `runs-on: github-homelab`. ARC creates up to one ephemeral runner, and scales back to zero
   after the job completes.

For a public repository, keep fork and other untrusted pull-request jobs on GitHub-hosted runners.
Allow `github-homelab` only for workflows and refs you control. See
[GitHub's secure-use guidance](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners).
