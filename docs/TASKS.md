# Tasks

This repository uses [Task](https://taskfile.dev/) as its task runner.

Run `task` to list all available tasks.

______________________________________________________________________

## Essential Tasks (Complete Reference: `task --list`)

### Core Tasks

| Task                             | Description                                                            |
| -------------------------------- | ---------------------------------------------------------------------- |
| `task lint`                      | Run pre-commit formatting, Actionlint, and ShellCheck                  |
| `task docs:serve`                | Preview the Zensical documentation site locally                        |
| `task docs:build`                | Build the static Zensical documentation site into `site/`              |
| `task encrypt`                   | Encrypt local gitignored secrets into `secrets/` with SOPS             |
| `task decrypt`                   | Decrypt local gitignored secrets from `secrets/` with SOPS             |
| `task dev:agents:test`           | Test shared agent installs and upgrade fallback without network access |
| `task dev:validate`              | Render apps with decryption and validate built-in resource schemas     |
| `task dev:validate:ci`           | Render and validate schemas with placeholder secrets (same as PR CI)   |
| `task dev:validate:bootstrap`    | Render the ArgoCD bootstrap chart and validate built-in schemas        |
| `task dev:validate:test`         | Test rendering, decryption, and schema failure handling with fixtures  |
| `task argocd:bootstrap`          | Bootstrap/update ArgoCD Helm release and root app                      |
| `task argocd:bootstrap:verify`   | Verify ArgoCD control-plane workloads                                  |
| `task bootstrap:talos`           | Bootstrap Talos cluster and fetch `kubeconfig`                         |
| `task bootstrap:apps`            | Bootstrap core platform charts (Cilium, CoreDNS, cert-manager, ArgoCD) |
| `task talos:generate-config`     | Render Talos machine configs and `talosconfig` with `talhelper`        |
| `task talos:apply-node IP=...`   | Apply rendered Talos machine config to an existing node                |
| `task talos:upgrade-node IP=...` | Upgrade Talos on a single node to `talos/talenv.yaml`                  |
| `task talos:upgrade-k8s`         | Upgrade Kubernetes control plane and kubelets to `talos/talenv.yaml`   |

______________________________________________________________________

## Branch Testing Workflow

```bash
task dev:worktree:create NAME=home-ops-my-change
cd worktrees/home-ops-my-change

task lint
task dev:validate
task dev:start   # patch ArgoCD refs to current branch
task dev:sync    # push + refresh while iterating
task dev:stop    # restore refs to main (always run)

cd ../..
task dev:worktree:remove NAME=home-ops-my-change
```

`task dev:start` / `task dev:sync` / `task dev:stop` require cluster access (`kubeconfig`).

If a branch changes `kubernetes/argocd/`, sync `home-ops-root` in ArgoCD after
`task dev:start`; the root Application does not sync automatically. Then run
`task dev:sync` again because applying the ApplicationSet restores its branch references
to `main`. After testing, run `task dev:stop` and sync `home-ops-root` again to restore
the root manifests from `main`.

`task dev:validate` requires the real age key. For a fresh checkout or a fork PR without secrets,
use `task dev:validate:ci`. This uses `example.com` and replaces encrypted values in temporary
app copies; it validates rendering but does not check secret contents or SOPS decryption.

Both render tasks run strict Kubeconform validation for built-in Kubernetes API groups, using
the Kubernetes version in `talos/talenv.yaml`. Custom resources and CRD definitions are excluded.
Missing schemas for other built-in resources fail validation. These checks require no cluster access.

Both tasks also render ArgoCD's Helmfile bootstrap release with placeholder settings and check its
built-in resource schemas. Bootstrap changes trigger the same PR validation workflow.

`mise install` installs pre-commit, Actionlint, ShellCheck, and Kubeconform. The Repository Quality
workflow runs `task lint` on every PR and skips only the local `no-commit-to-branch` hook.

GitHub Actions always uses placeholder rendering, so no age key or cluster credentials are needed
in GitHub secrets. Keep full decryption checks local with `task dev:validate`; ArgoCD also decrypts
with its existing age key when syncing the cluster.

______________________________________________________________________

## ArgoCD Health Checks

```bash
task dev:argocd:render
task dev:argocd:health
task dev:argocd:verify-health
task dev:argocd:validate-rbac
```
