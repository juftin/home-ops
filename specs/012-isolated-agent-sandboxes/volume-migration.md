# Volume Migration Plan: Old PVCs to New PVCs

This plan covers migrating existing cluster volumes to the new backup-backed PVC layout where desired, without losing data or disrupting running workloads unnecessarily. (`herdr` is being removed, so its PVCs are listed only for cleanup.)

## 1. Inventory & Target Layout

| App                      | Existing PVC                                                                        | Size              | Current SC                     | Target SC                                         | Action                                                                                        |
| ------------------------ | ----------------------------------------------------------------------------------- | ----------------- | ------------------------------ | ------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| `agents` (`agent-coder`) | *(new)* `home-agent-coder-0`                                                        | 20Gi              | —                              | `longhorn-backup` (`Prune=false`)                 | Created fresh on deploy                                                                       |
| `agents` (`agent-coder`) | *(new)* `docker-data-agent-coder-0`                                                 | 40Gi              | —                              | `longhorn-agent-dind` (no backup)                 | Created fresh on deploy                                                                       |
| `t3code`                 | `t3code-home-longhorn`                                                              | 80Gi              | `longhorn`                     | Keep `longhorn` + add `backup-only` job label     | **In-place (zero migration)** — or migrate to `longhorn-backup` only if reducing to 1 replica |
| `t3code`                 | `t3code-workspace-longhorn`                                                         | 20Gi              | `longhorn-backup`              | `longhorn-backup`                                 | Already migrated (no action)                                                                  |
| `t3code`                 | `t3code-agentsview-data-longhorn`                                                   | 2Gi               | `longhorn`                     | `longhorn`                                        | Rebuildable collector cache (no backup needed)                                                |
| `openclaw`               | `openclaw-home-longhorn`                                                            | 20Gi              | `longhorn`                     | `longhorn-backup` (`Prune=false`)                 | **Copy or label `backup-only`**                                                               |
| `openclaw`               | `openclaw-agentsview-data-longhorn`                                                 | 2Gi               | `longhorn`                     | `longhorn`                                        | Rebuildable collector cache                                                                   |
| `rex`                    | `rex-longhorn`                                                                      | 20Gi              | `longhorn`                     | `longhorn-backup` (`Prune=false`)                 | **Copy or label `backup-only`**                                                               |
| `agentsview`             | `agentsview-db-data-longhorn`                                                       | 10Gi              | `longhorn`                     | `longhorn` + `backup-only` (or `pg_dump` CronJob) | Prefer logical dump or quiescent backup                                                       |
| `agentsview`             | `agentsview-data-longhorn`                                                          | 1Gi               | `longhorn`                     | `longhorn`                                        | Config/state                                                                                  |
| `camply`                 | CNPG volume                                                                         | —                 | `longhorn-cnpg-local`          | Keep `longhorn-cnpg-local`                        | Already backed up by Barman                                                                   |
| `herdr`                  | `herdr-home-longhorn`, `herdr-workspace-longhorn`, `herdr-agentsview-data-longhorn` | 10Gi / 20Gi / 2Gi | `longhorn` / `longhorn-backup` | **Decommission**                                  | Archive if needed, then delete                                                                |

> **Fastest safe option (no data copy):** Because Longhorn `RecurringJob` groups are label-based, adding `recurring-job-group.longhorn.io/backup-only: enabled` to an existing **`longhorn`** Volume gives you **both** 3-way live replication + 6h/daily snapshots **and** daily SeaweedFS S3 backups at 02:30 UTC — with zero downtime and zero PVC copy.
>
> Use the PVC-to-PVC copy procedure below **only** when you specifically want to move data from an old PVC into a brand-new `longhorn-backup` PVC (1 replica, `best-effort`, ext4) or consolidate `t3code-workspace-longhorn` into `~/workspace` inside `home`.

## 2. Step-by-Step: Migrate an Old PVC into a New PVC

Repeat one app at a time (e.g., `rex`, then `openclaw`, then `t3code` if consolidating).

### Step 2.1 — Pre-flight Snapshot / Backup

Before touching any volume:

1. In Longhorn UI (or `kubectl -n longhorn-system`), trigger a manual **Snapshot** on the source volume.
2. Confirm the Longhorn SeaweedFS backup target (`default`) is `Available` and has enough free space.
3. Confirm the destination PVC is **empty** and already `Bound`.

### Step 2.2 — Create the Destination PVC (Without Attaching It Yet)

Add the new PVC definition in Git under `kubernetes/workloads/apps/<app>/pvc.yaml` with `argocd.argoproj.io/sync-options: Prune=false` and `storageClassName: longhorn-backup`. Let Argo CD sync it, leaving the existing app pointing at the old PVC for now.

### Step 2.3 — Quiesce the Source Workload

Scale the workload to `0` so no files or SQLite/state databases change mid-copy:

```sh
kubectl -n <ns> scale deploy/<app> --replicas=0
kubectl -n <ns> wait --for=delete pod -l app.kubernetes.io/instance=<app> --timeout=120s
```

*(If Argo CD `selfHeal` is active, pause auto-sync for `<app>` during the cutover, then re-enable afterward.)*

### Step 2.4 — Run a One-Shot Copy Job (Preserving UID/GID/Permissions)

Run a temporary Job mounting the old PVC read-only at `/src` and the new PVC read-write at `/dst`:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: pvc-migrate-<app>
  namespace: <ns>
spec:
  backoffLimit: 0
  template:
    spec:
      automountServiceAccountToken: false
      restartPolicy: Never
      containers:
        - name: copy
          image: docker.io/library/debian:13-slim
          command: [/bin/sh, -ec]
          args:
            - |
              if [ -n "$(find /dst -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit)" ]; then
                echo "Destination PVC is not empty; aborting." >&2
                exit 1
              fi
              tar -C /src --numeric-owner -cf - . | tar -C /dst --numeric-owner --same-owner --same-permissions -xf -
              sync
              echo "Copy complete."
          volumeMounts:
            - name: src
              mountPath: /src
              readOnly: true
            - name: dst
              mountPath: /dst
      volumes:
        - name: src
          persistentVolumeClaim:
            claimName: <old-pvc>
        - name: dst
          persistentVolumeClaim:
            claimName: <new-pvc>
```

Check completion and compare top-level sizes and ownership:

```sh
kubectl -n <ns> logs -f job/pvc-migrate-<app>
```

### Step 2.5 — Optional: Consolidate `t3code` Workspace into `$HOME/workspace`

If you want `t3code` to match the single-PVC layout used by `agents`:

1. Ensure the new `t3code-home-backup` PVC is sized for **both** home and workspace (e.g., `100Gi`).
2. Copy `t3code-home-longhorn` → `/dst`.
3. Copy `t3code-workspace-longhorn` → `/dst/workspace` (only if `/dst/workspace` is empty or merged carefully).
4. Update `t3code/values.yaml` to remove the separate `workspace` mount and set `workingDir: /home/node/workspace`.

### Step 2.6 — Cut Over via Git (Argo CD)

1. Update `kubernetes/workloads/apps/<app>/values.yaml` to set `existingClaim: <new-pvc>`.
2. Open/merge the PR and re-enable Argo CD auto-sync if paused.
3. Verify the app starts healthy, provider auth/dotfiles work, and test files/sessions are present.
4. Delete the temporary copy Job: `kubectl -n <ns> delete job pvc-migrate-<app>`.

### Step 2.7 — Rollback & Retention

- **Rollback:** Revert `existingClaim` back to `<old-pvc>` in Git and let Argo CD sync. Because the old PVC was mounted read-only and has `Prune=false`, it remains completely intact.
- **Cleanup (after 7 days and 1+ verified S3 backup):**
  1. Confirm the new volume has at least one `Completed` backup in Longhorn UI.
  2. Remove the old PVC manifest from Git and delete the old PVC manually (`kubectl -n <ns> delete pvc <old-pvc>`).

## 3. Decommissioning `herdr` PVCs

After PR merges and Argo CD prunes the `herdr` Application:

1. Because `herdr-home-longhorn` and `herdr-workspace-longhorn` have `argocd.argoproj.io/sync-options: Prune=false` (if set) or remain in the `herdr` namespace, verify what's left:
   ```sh
   kubectl -n herdr get pvc
   ```
2. If you want a final archive, copy or trigger one last Longhorn backup on `herdr-workspace-longhorn` / `herdr-home-longhorn` first.
3. Delete the remaining PVCs and namespace:
   ```sh
   kubectl -n herdr delete pvc --all
   kubectl delete ns herdr
   ```
4. Remove the `herdr` OAuth/proxy artifacts inside Authentik if any orphaned records remain (Argo CD blueprint sync handles `authentik` reconciliation automatically).

## 4. Verification Checklist

- [ ] New PVCs are `Bound` on `longhorn-backup` with `Prune=false`.
- [ ] Every migrated app starts healthy with intact dotfiles, auth tokens, and `~/workspace` files.
- [ ] Longhorn UI shows each backed-up volume enrolled in the `backup-only` RecurringJob group with a `Completed` backup after 02:30 UTC.
- [ ] Old PVCs are retained for 7 days before deletion.
- [ ] `herdr` PVCs and namespace are archived (if desired) and deleted.
