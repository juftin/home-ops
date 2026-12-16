# Home Assistant

Home Assistant Container runs in the `homeassistant` namespace with a node-local PVC at
`/config`. Connect to `https://homeassistant.<tailnet-DNS-suffix>` from a device allowed by the
tailnet policy. Home Assistant handles sign-in. The Tailscale operator terminates HTTPS, and
Cilium allows traffic on port 8123 from this app's Tailscale proxy. Follow the
[Tailscale setup](TAILSCALE-SETUP.md) for MagicDNS, HTTPS certificates, and tailnet grants.

## Migrate from the Docker Compose deployment

The [legacy Compose service](https://github.com/juftin/homelab/tree/main/apps/homeassistant)
bind-mounts `configuration.yaml` separately from its data directory. Take the backup from the
running application so it sees both mounts, including hidden application state.

For a shared handoff directory, place the backup in `app-transfers/homeassistant/` on the
[`/media/nas` NFS share](STORAGE-AND-BACKUPS.md#application-transfers-over-nfs).
Copy it to the workstation you will use to upload the backup during onboarding.
For a raw filesystem copy, follow the [one-time import workflow](STORAGE-AND-BACKUPS.md#migrate-one-app-at-a-time)
and append the separately mounted `configuration.yaml` before computing the archive's
checksum. Run this on the Ubuntu host with `archive` set to the path printed by the
archive procedure. The appended file is extracted last if the data directory also
contained a `configuration.yaml`.

```bash
sudo tar --append --file="$archive" --numeric-owner \
  --directory="$HOME/docker/homelab/apps/homeassistant" ./configuration.yaml
sha256sum -- "$archive"
```

1. On the source, create and download a [full Home Assistant backup](https://www.home-assistant.io/common-tasks/general/backups/)
   including the database if you want to preserve history. Save its emergency kit separately.
   Check the source version and data size against the destination image and available storage.
   If no legacy instance was ever enabled, use the new instance's regular onboarding.

2. After Argo CD deploys the destination, confirm its welcome screen loads over Tailscale.
   Stop the legacy Compose service before restoring so automations only run on one instance.
   Remove the legacy Traefik route and any dedicated public DNS or tunnel rule.

3. For the restore and initial proxy configuration, use a local port-forward. The restored
   configuration may still trust the old Traefik network.

   ```bash
   kubectl -n homeassistant port-forward svc/homeassistant 8123:8123
   ```

   Open `http://localhost:8123`, choose **Upload backup**, and restore the backup. Keep the
   backup and emergency kit outside Git.

4. After the restore, update Home Assistant's HTTP settings. If the restored configuration
   defines an `http:` block in `/config/configuration.yaml`, merge the following values into that
   block, replacing the legacy trusted proxy ranges. For installations that manage HTTP settings
   in the UI, update them under **Settings → System → Network → HTTP server**.

   ```yaml
   http:
     use_x_forwarded_for: true
     trusted_proxies:
       - 10.42.0.0/16
   ```

   The cluster pod CIDR covers proxy pods after rescheduling. The Cilium policy limits which
   pods can reach Home Assistant. Restart Home Assistant after changing the HTTP settings, then
   set its URL and the companion app's server URL to the Tailscale HTTPS hostname.

5. Verify sign-in, dashboards, history, automations, and device integrations from an allowed
   Tailscale client. Confirm the old public hostname no longer serves Home Assistant and the new
   endpoint is unreachable from a device off the tailnet. Keep the old volume and backup until
   these checks pass.

The workload uses pod networking, like the legacy bridged container. Check any integrations that
depend on LAN discovery, multicast, or hardware access during cutover. If you roll back, stop the
destination through GitOps before restarting the legacy service. Keep its Traefik route disabled.
