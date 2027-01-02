# Validation Guide

This guide describes checks, not permission to execute migration. Complete the inventory, backup and separately recorded approvals in [tasks.md](tasks.md) first. Do not include secrets in the record.

1. From the repository worktree run `task lint` followed by `task dev:validate`; use `task dev:validate:ci` when full decryption is unavailable and report its limitations. Inspect rendered app configuration, volume placement and scheduling.
2. With all writers stopped, verify each app's consistent backup and restored PVC, ownership and expected files. Verify source and destination media comparison has no unexplained differences via dry-run metadata diff, content-integrity verification, and hardlink inode topology check before any source wipe.
3. Verify both identified pool members are healthy and resilver is complete (with persistent-session logs). Verify the worker is Ready, pool-identity marker is present, and pool is mounted at `/var/mnt/tank`; reboot with operator coordination and repeat without manual import.
4. Verify the pool-identity guard prevents workloads from starting and surfaces clear events/logs when the mount or marker file is absent (negative acceptance check). Verify observability signals/alerts for ZFS degradation, mount failure, Argo CD health, and workload crash loops. Verify all app PVCs are bound and workloads stable. Create and remove a temporary hardlink across the download and media directories; compare inode and device numbers.
5. Check libraries, download-client connectivity, existing torrent data and seeding, playback and watch history; test hardware transcoding if required. Record results and retain the cold backup at least seven days.
6. If branch testing is used, follow `task dev:start`/`task dev:sync` and always run `task dev:stop`, including on failure, to restore Argo CD refs.
