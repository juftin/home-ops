# Secrets Management

This repository uses two complementary secret layers:

1. **1Password + External Secrets Operator (ESO)** — preferred for all application secrets.
2. **SOPS + age** — used for cluster bootstrap secrets, shared cluster variables (`SECRET_DOMAIN`), Talos machine secrets, and local operator backups in `secrets/`.

Never commit plaintext secrets to Git.

______________________________________________________________________

## When to Use Which

| Secret Type                                                           | Mechanism                           | Location                                                                     |
| --------------------------------------------------------------------- | ----------------------------------- | ---------------------------------------------------------------------------- |
| Application credentials, API keys, DB passwords, webhooks, Tailscale  | **ExternalSecret** + **1Password**  | `kubernetes/workloads/apps/<app>/externalsecret.yaml`                        |
| Cluster bootstrap (`sops-age`, ArgoCD OIDC, Cloudflare, cert-manager) | **SOPS** (`*.sops.yaml`)            | `bootstrap/`, `kubernetes/components/sops/`, `kubernetes/workloads/<infra>/` |
| Talos cluster PKI & etcd secrets                                      | **SOPS** (`*.sops.yaml`)            | `talos/talsecret.sops.yaml`                                                  |
| Local operator files (`kubeconfig`, deploy keys, tunnel JSON)         | **SOPS** (`task encrypt`/`decrypt`) | `secrets/*.enc.*`                                                            |

______________________________________________________________________

## 1Password + External Secrets Operator

ESO runs in `external-secrets` alongside a 1Password Connect server (`kubernetes/workloads/external-secrets/onepassword/`) that exposes a cluster-wide `ClusterSecretStore` named `onepassword`.

### Adding a New App Secret

1. Create an item in the **homelab** 1Password vault.

   - Use **Login** (not **Server**) for items tied to a browser URL so 1Password autofill works.

2. Add an `externalsecret.yaml` in `kubernetes/workloads/apps/<app>/` and list it in that app's `kustomization.yaml`:

   ```yaml
   apiVersion: external-secrets.io/v1
   kind: ExternalSecret
   metadata:
     name: my-app
     namespace: my-app
   spec:
     refreshInterval: 1h
     secretStoreRef:
       kind: ClusterSecretStore
       name: onepassword
     target:
       name: my-app-secret
       creationPolicy: Owner
     dataFrom:
       - extract:
           key: my-app
   ```

3. Validate offline with `task lint && task dev:validate`.

### Verifying ExternalSecrets

```sh
kubectl get clustersecretstore onepassword
kubectl get externalsecrets -A
kubectl describe externalsecret <name> -n <namespace>
```

### Rotating a 1Password Secret

For Authentik's database credentials, use the [coordinated PostgreSQL rotation](AUTHENTIK-MIGRATION.md#rotate-postgresql-credentials).

Update the field in 1Password. ESO polls every `refreshInterval` (typically `1h`), or force an immediate sync:

```sh
kubectl annotate externalsecret <name> -n <namespace> force-sync="$(date +%s)" --overwrite
```

Workloads annotated for **Reloader** restart automatically when the target Kubernetes `Secret` changes.

See [kubernetes/workloads/external-secrets/README.md](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/external-secrets/README.md) for 1Password Connect bootstrap details.

______________________________________________________________________

## SOPS + age

Encryption rules are defined in [`.sops.yaml`](https://github.com/juftin/home-ops/blob/main/.sops.yaml):

- `talos/.*\.sops\.ya?ml`: encrypts all values.
- `(bootstrap|kubernetes)/.*\.sops\.ya?ml`: encrypts only `data` and `stringData` fields so Kubernetes metadata remains readable.

ArgoCD's repo-server mounts the `sops-age` Secret (applied during `task bootstrap:apps` from `bootstrap/sops-age.sops.yaml`) and decrypts `*.sops.yaml` files during Kustomize CMP rendering.

### Editing a SOPS File

Ensure `age.key` is present at the repository root (`SOPS_AGE_KEY_FILE` is set automatically by `.mise.toml` and `Taskfile.yaml`):

```sh
# Edit in place (decrypts to a temp file in $EDITOR, re-encrypts on save)
sops kubernetes/workloads/network/pomerium/groups.sops.yaml

# Encrypt a newly created *.sops.yaml file in place
sops --encrypt --in-place path/to/secret.sops.yaml
```

### Local Operator Secrets (`task encrypt` / `task decrypt`)

Gitignored local files (`kubeconfig`, `cloudflare-tunnel.json`, `github-deploy.key`, `github-deploy.key.pub`, `github-push-token.txt`) have SOPS-encrypted copies under `secrets/`:

```sh
task decrypt   # restore local gitignored files from secrets/
task encrypt   # re-encrypt local files into secrets/
```

> [!IMPORTANT]
> Back up `age.key` securely in 1Password (outside the cluster). Losing `age.key` makes all SOPS-encrypted files in Git unrecoverable.
