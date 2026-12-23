# ntfy Setup

[ntfy](https://ntfy.sh) provides pub-sub push notifications with no application authentication;
network policy and route allowlisting control who can publish:

| Address                                           | Subscribe               | Publish                                 |
| ------------------------------------------------- | ----------------------- | --------------------------------------- |
| `https://ntfy.camply.rocks` (`envoy-external`)    | Anyone, no credentials  | Blocked (HTTP `404`)                    |
| `http://ntfy.ntfy.svc.cluster.local:8080`         | Cluster callers         | Cluster callers, no credentials         |
| `https://ntfy.<tailnet-DNS-suffix>` (`tailscale`) | Allowed tailnet clients | Allowed tailnet clients, no credentials |

All topics and cached messages are publicly readable; topic names are not an authorization boundary.

## Network Boundary

- **Public `HTTPRoute`** (`ntfy-https` listener on `envoy-external`, `camply-rocks-production-tls`):
  Allowlists `GET` for topic pages, subscriptions (`json`, `sse`, `raw`, `ws`, `auth`), web assets,
  `v1/(health|config|account)`, and `GET`/`HEAD` attachment downloads. Everything else returns
  `404` — including [GET publish aliases](https://docs.ntfy.sh/publish/#webhooks-publish-via-get)
  (`/publish`, `/send`, `/trigger`) and GET clear/delete endpoints. Re-check the regex allowlist
  against upstream `server/server.go` when upgrading ntfy.
- **ClusterIP & Tailscale**: Full API access, including publishing, is available only inside the
  cluster and over the private Tailscale `Ingress` (`ingress-proxies`, no Funnel). Do not add any
  public route, NodePort, or LoadBalancer for the full API.
- **NetworkPolicy**: Permits TCP `8080` only from cluster pods (including Envoy and Tailscale
  proxies) and TCP `9090` (metrics) only from `observability`. Isolated agent pods cannot publish
  unless granted explicit egress.

## Configuration

Settings live in
[`ntfy/values.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/ntfy/values.yaml):

| Setting                                            | Value                       | Purpose                                                   |
| -------------------------------------------------- | --------------------------- | --------------------------------------------------------- |
| `auth-default-access`                              | `read-write`                | No app auth; network layer restricts writes               |
| `enable-login` / `require-login` / `enable-signup` | `false`                     | No accounts or registration                               |
| `behind-proxy` / `proxy-trusted-hosts`             | `true` / `10.42.0.0/16`     | Real client IP rate limiting behind Envoy and cloudflared |
| `cache-duration`                                   | `24h`                       | Retain messages for reconnecting subscribers              |
| `attachment-*`                                     | 2G total, 15M file, 24h TTL | Attachment cache limits                                   |
| `upstream-base-url`                                | `https://ntfy.sh`           | Forward message IDs for iOS instant push                  |
| `metrics-listen-http`                              | `:9090`                     | Dedicated metrics port scraped by `ServiceMonitor`        |

One non-root replica (`Recreate`, `readOnlyRootFilesystem: true`) mounts `ntfy-longhorn` (`10Gi`,
`longhorn`) at `/var/lib/ntfy` for `cache.db` and attachments. Envoy's `BackendTrafficPolicy`
disables request timeouts for streaming subscriptions.

## Usage

```sh
# Subscribe publicly (no credentials)
curl -N https://ntfy.camply.rocks/homelab/json

# Publish from a cluster pod (no credentials)
curl -d "Backup finished" http://ntfy.ntfy.svc.cluster.local:8080/homelab

# Publish from a tailnet device (no credentials)
curl -d "Backup finished" https://ntfy.<tailnet-DNS-suffix>/homelab
```

## Verify

```sh
# Offline route allowlist regression tests
python3 scripts/tests/test-ntfy-public-route.py

# Public writes must return 404
curl -s -o /dev/null -w '%{http_code}\n' -d test https://ntfy.camply.rocks/test
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -d test https://ntfy.camply.rocks/test
for alias in publish send trigger; do
  curl -s -o /dev/null -w '%{http_code}\n' "https://ntfy.camply.rocks/test/$alias?message=test"
done

# Publish from tailnet (expect 200), then read publicly (expect 200)
curl -s -o /dev/null -w '%{http_code}\n' -d test https://ntfy.<tailnet-DNS-suffix>/test
curl -s -w '\n%{http_code}\n' 'https://ntfy.camply.rocks/test/json?poll=1&since=all'
curl -s https://ntfy.camply.rocks/v1/health
```
