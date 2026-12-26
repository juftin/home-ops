# Secrets Management

This repository uses two complementary secret layers:

1. **1Password + External Secrets Operator (ESO)** — preferred for all application secrets.
2. **SOPS + age** — used for bootstrap secrets, shared cluster variables (`SECRET_DOMAIN`), Talos
   machine secrets, and encrypted local operator files in `secrets/`.

Never commit plaintext secrets to Git.

## When to Use Which

| Secret Type                                                           | Mechanism                           | Location                                                                     |
| --------------------------------------------------------------------- | ----------------------------------- | ---------------------------------------------------------------------------- |
| Application credentials, API keys, DB passwords, webhooks, Tailscale  | **ExternalSecret** + **1Password**  | `kubernetes/workloads/apps/<app>/externalsecret.yaml`                        |
| Cluster bootstrap (`sops-age`, ArgoCD OIDC, Cloudflare, cert-manager) | **SOPS** (`*.sops.yaml`)            | `bootstrap/`, `kubernetes/components/sops/`, `kubernetes/workloads/<infra>/` |
| Talos cluster PKI & etcd secrets                                      | **SOPS** (`*.sops.yaml`)            | `talos/talsecret.sops.yaml`                                                  |
| Local operator files (`kubeconfig`, deploy keys, tunnel JSON)         | **SOPS** (`task encrypt`/`decrypt`) | `secrets/*.enc.*`                                                            |

## 1Password + External Secrets Operator

ESO runs in `external-secrets` with 1Password Connect
([`kubernetes/workloads/external-secrets/onepassword/`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/external-secrets/onepassword/)),
exposing `ClusterSecretStore/onepassword`. See
[`kubernetes/workloads/external-secrets/README.md`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/external-secrets/README.md)
for initial Connect bootstrap details.

### Adding a New App Secret

1. Create an item in the **homelab** 1Password vault. Use **Login** (not **Server**) for items tied
   to a browser URL so 1Password autofill works.

2. Add `externalsecret.yaml` in `kubernetes/workloads/apps/<app>/` and list it in
   `kustomization.yaml`:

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

3. Run `task lint && task dev:validate`.

### Verifying & Rotating Secrets

```sh
kubectl get clustersecretstore onepassword
kubectl get externalsecrets -A
kubectl describe externalsecret <name> -n <namespace>

# Force an immediate refresh after updating a 1Password item
kubectl annotate externalsecret <name> -n <namespace> force-sync="$(date +%s)" --overwrite
```

Workloads annotated with `reloader.stakater.com/auto: "true"` restart automatically when a target
Secret changes. CloudNativePG clusters (`authentik-cnpg`, `camply-cnpg`) manage their own
application passwords via CNPG-generated `*-app` Secrets synced through namespaced
`SecretStore/cnpg-kubernetes` stores; see
[CloudNativePG (PostgreSQL)](STORAGE-AND-BACKUPS.md#cloudnativepg-postgresql).

## SOPS + age

Encryption rules live in [`.sops.yaml`](https://github.com/juftin/home-ops/blob/main/.sops.yaml):

- `talos/.*\.sops\.ya?ml`: encrypts all values.
- `(bootstrap|kubernetes)/.*\.sops\.ya?ml`: encrypts only `data` and `stringData` fields so
  Kubernetes metadata remains readable.

ArgoCD's `repo-server` mounts `sops-age` (from `bootstrap/sops-age.sops.yaml`) and decrypts
`*.sops.yaml` during CMP rendering.

```sh
# Edit an existing SOPS file in place ($EDITOR)
sops kubernetes/components/sops/cluster-secrets.sops.yaml

# Encrypt a new *.sops.yaml file in place
sops --encrypt --in-place path/to/secret.sops.yaml
```

### Local Operator Backups (`task encrypt` / `task decrypt`)

Gitignored local files (`kubeconfig`, `cloudflare-tunnel.json`, `github-deploy.key`,
`github-deploy.key.pub`, `github-push-token.txt`) are stored encrypted under `secrets/`:

```sh
task decrypt   # restore local gitignored files from secrets/
task encrypt   # re-encrypt local files into secrets/
```

> [!IMPORTANT]
> Back up `age.key` in 1Password outside the cluster. Losing `age.key` makes all SOPS-encrypted
> files in Git unrecoverable.
