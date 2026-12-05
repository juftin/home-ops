# Gitea and Gitea Actions implementation plan

- Use the official Gitea chart with a single rootless instance, SQLite, and a node-local data PVC.
- Expose HTTPS through Tailscale and source administrator credentials and the bootstrap token from
  1Password through External Secrets.
- Run Gitea Runner in a dedicated namespace with persisted registration and namespaced permissions
  to create job pods. Jobs reach Gitea through its ClusterIP Service and get no Kubernetes service
  account token.
- Restrict backend and job network access. Enforce baseline Pod Security in the runner namespace.

Run `task lint` and `task dev:validate`. Use `task dev:validate:ci` for offline validation.
Use the Argo CD branch testing workflow and the private-repo smoke test for live acceptance.
