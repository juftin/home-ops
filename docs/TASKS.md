# Tasks

This repository uses [Task](https://taskfile.dev/) as its task runner. Run `task` (or `task --list`)
to see all tasks.

## Core Tasks

| Task                             | Description                                                             |
| -------------------------------- | ----------------------------------------------------------------------- |
| `task lint`                      | Run pre-commit formatting, Actionlint, and ShellCheck                   |
| `task docs:serve`                | Preview the Zensical documentation site locally                         |
| `task docs:build`                | Build the static Zensical documentation site into `site/`               |
| `task encrypt`                   | Encrypt local gitignored secrets into `secrets/` with SOPS              |
| `task decrypt`                   | Decrypt local gitignored secrets from `secrets/` with SOPS              |
| `task dev:agents:test`           | Test shared agent installation and cached-version fallback offline      |
| `task dev:validate`              | Render apps with SOPS decryption and validate built-in resource schemas |
| `task dev:validate:ci`           | Render and validate schemas with placeholder secrets (matches PR CI)    |
| `task dev:validate:bootstrap`    | Render the ArgoCD bootstrap chart and validate built-in schemas         |
| `task dev:validate:test`         | Test rendering, decryption, and schema failure handling with fixtures   |
| `task argocd:bootstrap`          | Bootstrap/update ArgoCD Helm release and root app                       |
| `task argocd:bootstrap:verify`   | Verify ArgoCD control-plane workloads                                   |
| `task bootstrap:talos`           | Bootstrap Talos cluster and fetch `kubeconfig`                          |
| `task bootstrap:apps`            | Bootstrap core platform charts (Cilium, CoreDNS, cert-manager, ArgoCD)  |
| `task talos:generate-config`     | Render Talos machine configs and `talosconfig` with `talhelper`         |
| `task talos:apply-node IP=...`   | Apply rendered Talos machine config to an existing node                 |
| `task talos:upgrade-node IP=...` | Upgrade Talos on a single node to `talos/talenv.yaml`                   |
| `task talos:upgrade-k8s`         | Upgrade Kubernetes control plane and kubelets to `talos/talenv.yaml`    |
| `task talos:etcd-snapshot`       | Snapshot etcd from a control-plane node into `etcd-snapshots/`          |
| `task talos:reset`               | Destructively wipe and reset Talos nodes back to maintenance mode       |

## Branch Testing Workflow

Use an isolated git worktree (`task dev:worktree:create` symlinks `age.key` and `kubeconfig`):

```sh
task dev:worktree:create NAME=home-ops-my-change
cd worktrees/home-ops-my-change

task lint
task dev:validate
task dev:start   # push branch and patch ArgoCD refs to current branch
task dev:sync    # push additional commits and refresh
task dev:stop    # restore ArgoCD refs back to main (always run)

cd ../..
task dev:worktree:remove NAME=home-ops-my-change
```

`task dev:start`, `task dev:sync`, and `task dev:stop` require `kubeconfig`. Always run
`task dev:stop` when finished — even if a test fails — so ArgoCD reconciles `main`.

If your branch edits `kubernetes/argocd/`, `home-ops-root` auto-syncs the branch's `ApplicationSet`
(whose Git revision still points at `refs/heads/main`). Run `task dev:sync` afterward to re-patch
the `ApplicationSet` to your branch, and run `task dev:stop` once done to restore `main`.

`task dev:validate` requires `age.key`. Without secrets (fresh checkout or fork PR), run
`task dev:validate:ci` instead — it substitutes `example.com` and placeholders in temporary copies,
checking rendering and strict Kubeconform schemas for built-in API groups against
`talos/talenv.yaml`'s Kubernetes version (CRDs and custom resources are excluded). Both tasks also
render and schema-check ArgoCD's Helmfile bootstrap release.

## Post-Merge Verification

Run after ArgoCD, Authentik, or Gateway changes merge to `main`:

```sh
task dev:argocd:health
task dev:argocd:verify-health
kubectl get applications -n argocd

kubectl get pods,pdb,httproute,externalsecret,cluster -n authentik
kubectl get gateway -n network envoy-external envoy-internal --show-labels
```

Expected:

- ArgoCD control-plane workloads and Applications are `Synced` and `Healthy`.
- `authentik-server`, `authentik-worker`, and `authentik-cnpg` are ready; `HTTPRoute/authentik` and
  `HTTPRoute/authentik-protected` are accepted.
- `envoy-external` retains `home-ops.io/cloudflare-dns=true`.

If authentication or routing checks fail, see
[Authentication Troubleshooting](AUTHENTICATION.md#troubleshooting) or revert the commit.

## ArgoCD Utilities

```sh
task dev:argocd:render
task dev:argocd:health
task dev:argocd:verify-health
task dev:argocd:validate-rbac
```
