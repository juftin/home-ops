# Home Assistant

[Home Assistant](https://www.home-assistant.io/) Container runs in `homeassistant` (1 replica,
`Recreate`) at `https://homeassistant.<tailnet-DNS-suffix>` over the shared Tailscale
`ingress-proxies` ProxyGroup. Home Assistant handles its own authentication. See
[Tailscale Setup](TAILSCALE-SETUP.md) for MagicDNS, HTTPS certificates, and tailnet policies.

## Runtime and Storage

- **Storage**: `homeassistant-longhorn` (`20Gi`, `longhorn`) mounted at `/config`.
- **Git-managed config**: `ConfigMap/homeassistant-config` mounts
  [`configuration.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/homeassistant/configuration.yaml)
  read-only at `/config/configuration.yaml` (enabling `use_x_forwarded_for`, `trusted_proxies` for
  `10.42.0.0/16` and loopback/link-local, `ip_ban_enabled` after 5 failed logins, and 90-day
  recorder auto-purge/repack). Edit that file in Git rather than inside the pod. An init container
  creates empty `automations.yaml`, `scripts.yaml`, and `scenes.yaml` files on first boot.
- **Network policy**: `CiliumNetworkPolicy` allows TCP `8123` only from Tailscale proxy pods in
  `tailscale`.

## Backup and Restore

1. Forward the UI port locally when restoring or bypassing proxy settings:

   ```sh
   kubectl -n homeassistant port-forward svc/homeassistant 8123:8123
   ```

2. Open `http://localhost:8123` and upload or download a
   [full Home Assistant backup](https://www.home-assistant.io/common-tasks/general/backups/). Keep
   backups and emergency kits outside Git.

3. Because `/config/configuration.yaml` is mounted read-only from Git, merge any restored `http:`
   or `recorder:` changes into
   [`kubernetes/workloads/apps/homeassistant/configuration.yaml`](https://github.com/juftin/home-ops/blob/main/kubernetes/workloads/apps/homeassistant/configuration.yaml)
   and sync through Argo CD.

4. For raw filesystem transfers from legacy Docker volumes, use
   [Migrating Legacy Docker Appdata over NFS](STORAGE-AND-BACKUPS.md#migrating-legacy-docker-appdata-over-nfs).

## Verify

```sh
kubectl get pods,pvc -n homeassistant
kubectl get ingress -n homeassistant homeassistant-tailscale
```

Confirm the UI loads over Tailscale HTTPS, automations and integrations function, and off-tailnet
devices cannot reach it.
