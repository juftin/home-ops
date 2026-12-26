# Lunch Money Setup

[Lunch Money](https://github.com/juftin/lunchmoney-app) runs its MCP server, REST API, and
dashboard privately on LAN (`https://lunchmoney.${SECRET_DOMAIN}` and
`https://lunchmoney-app.${SECRET_DOMAIN}` via `envoy-internal` + `k8s-gateway`) and over Tailscale
(`https://lunchmoney.<tailnet-DNS-suffix>`, MCP at `/mcp`). There is no public route.

## 1Password Configuration

Create an item named `lunchmoney` in the **homelab** vault:

| Field                     | Type     | Required | Description                                                                      |
| ------------------------- | -------- | -------- | -------------------------------------------------------------------------------- |
| `LUNCHMONEY_ACCESS_TOKEN` | Password | Yes      | Lunch Money developer API access token                                           |
| `POSTGRES_PASSWORD`       | Password | Yes      | Password for PostgreSQL user `lunchmoney`                                        |
| `LUNCHMONEY_APP_API_KEY`  | Password | No       | Synced into `lunchmoney-secret` if added; not currently wired into `values.yaml` |

`ExternalSecret/lunchmoney` syncs the item into `lunchmoney-secret`; Reloader restarts workloads on
changes. `tailscale-config` is distributed by the Tailscale `ClusterExternalSecret`.

## Components

All controllers run in `lunchmoney`:

- **`lunchmoney-app`** (port `8000`, `RollingUpdate`): Gunicorn/Uvicorn serving `/`, REST API, and
  `/mcp`. Waits for PostgreSQL and Valkey via init container. OpenClaw is allowed egress to this
  Service only.
- **`lunchmoney-scheduler`** (`Recreate`): Runs `lunchmoney-app schedule` hourly (`America/Denver`).
- **`lunchmoney-db`** (`postgres:17-alpine`, `Recreate`): `lunchmoney-db-data-longhorn` (`5Gi`,
  `longhorn`).
- **`lunchmoney-valkey`** (`valkey:9-alpine`, `Recreate`): `lunchmoney-valkey-data-longhorn`
  (`1Gi`, `longhorn`).

## Verify

```sh
kubectl get externalsecret -n lunchmoney lunchmoney tailscale-config
kubectl get pods,pvc -n lunchmoney
kubectl get httproute -n lunchmoney
kubectl get ingress -n lunchmoney lunchmoney-tailscale
```
