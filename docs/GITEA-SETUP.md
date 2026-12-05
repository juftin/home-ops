# Gitea and Gitea Actions

After sync, open `https://gitea.<tailnet-DNS-suffix>` over Tailscale. Use that URL for the web UI
and HTTPS Git remotes. Gitea Actions uses `gitea-http.gitea.svc.cluster.local` inside Kubernetes.

## Bootstrap Gitea

1. Confirm the [Tailscale setup](TAILSCALE-SETUP.md) is working. MagicDNS, HTTPS certificates,
   and the existing `TAILSCALE_DNS_SUFFIX` field are required.

2. Create a **Login** item named `gitea` in the **homelab** vault with the Tailscale URL and these fields.

   | Field          | Value                                  |
   | -------------- | -------------------------------------- |
   | `username`     | Gitea administrator username           |
   | `password`     | Unique Gitea administrator password    |
   | `runner-token` | Random 48-character hexadecimal string |

3. Sync `gitea` and `gitea-actions` through Argo CD. External Secrets copies the shared
   registration token to both namespaces. Gitea accepts the token on startup and the runner
   saves its registration to `gitea-runner-data`.

4. Sign in over Tailscale. Under **Site Administration → Actions → Runners**, verify that
   `homelab-kubernetes` is online and advertises `ubuntu-latest`.

Self-registration is disabled. Create additional users through **Site Administration**. For Git
clients, use a [Gitea token](https://docs.gitea.com/cli/authentication/#access-token) with the appropriate
repository scope as the HTTPS credential. The `gitea-shared-storage` PVC holds repositories,
configuration, SQLite, and artifacts. Include it in off-node backups before using Gitea as the
primary copy of a repository. Argo CD can recreate Gitea from `juftin/home-ops` on GitHub during
cluster recovery.

To rotate the runner registration token, set a fresh `runner-token` in 1Password. Gitea reads the
replacement on startup and invalidates the previous token. Wait for External Secrets to sync and
Reloader to restart Gitea before registering a new runner.

## Verify Gitea Actions

Create a private repository, enable **Settings → Enable Repository Actions**, then push this file
as `.gitea/workflows/smoke.yaml`. Check the **Actions** tab for a successful checkout and verify the
commit SHA printed there. This exercises runner registration, pod creation, and Git credentials.

```yaml
name: Smoke test
on: [push]
jobs:
  checkout:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: |
          git rev-parse HEAD
          test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
```

The runner handles one job at a time. The Kubernetes backend supports shell and JavaScript steps
and service containers. Docker actions and `docker://` steps require a separate Docker-backed runner.
Unqualified actions such as `actions/checkout@v4` resolve to GitHub.com by default. See
[Gitea's Kubernetes runner documentation](https://docs.gitea.com/runner/installation/kubernetes/)
and [Gitea's Actions compatibility notes](https://docs.gitea.com/usage/actions/comparison/).
