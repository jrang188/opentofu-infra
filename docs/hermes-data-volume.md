# Hermes data volume

`/home/hermes/.hermes` holds the agent's state, sandboxes, tools, and cache; it
is the part of the VM that keeps growing. Moving it to a dedicated Hetzner Cloud
Volume frees space on the 38 GB root disk without buying a larger server type.
Rootless Docker's own storage stays on the root disk.

Terraform owns the volume — `hcloud_volume.hermes_data` in
`terraform/hermes/volume.tf` — including creation, attachment, formatting, size,
and delete protection. Everything below (the mount, the systemd ordering, and
the one-time data move) is host configuration done by hand, like the rootless
Docker setup in [`hermes-vm-bootstrap.md`](hermes-vm-bootstrap.md). After a
server rebuild, if the volume was retained, follow
[Reattaching a populated volume](#reattaching-a-populated-volume), not the
one-time migration.

## Cutover status — 2026-12-16 UTC

The migration and reboot test passed. Do **not** run the migration again.

### Done

- [x] Checked the integrity of the pre-cutover ZIP on a separate machine.
- [x] Copied the data to the staged volume while Hermes was online.
- [x] Stopped all writers. Ran the final checksum sync and verified that the
  dry run found no differences.
- [x] Mounted the volume at `/home/hermes/.hermes`. Kept the original data at
  `/home/hermes/.hermes.pre-volume` on the root disk.
- [x] Activated the existing 4 GiB `/swapfile`. Rebuilt the web app after the
  earlier build ran out of memory.
- [x] Disabled the duplicate `hermes-syncthing.service`. Kept
  `syncthing.service` enabled.
- [x] Rebooted and verified automatic startup: the volume mounted, swap
  activated, and the gateway, Docker, Syncthing, and `camofox` started.
- [x] Verified the gateway's web app over Tailscale. The operator signed in
  after reboot, sent a message, and received a reply. The old
  `hermes-dashboard.service` remains disabled.

### Disk usage at 04:14 UTC

- Root disk (`/dev/sda1`): **93% used**, with **2.7 GiB free**.
- Data volume (`/dev/sdb`): **28% used**, with **34 GiB free**.
- The rollback copy uses about **13 GiB** on the root disk. That space is
  not free until the copy is removed.

### Left

- [ ] Keep `.hermes.pre-volume` for at least one day of normal operation
  after the cutover. Monitor free space on `/` while the old copy remains.
- [ ] Make and verify a fresh off-VM backup of the data on the **mounted
  volume**. The pre-cutover ZIP does not include later writes.
- [ ] After both checks pass, remove `.hermes.pre-volume` as described in
  [step 7](#moving-the-existing-data-one-time). Run `df -h /` to verify that
  the root disk recovered space.
- [ ] Set up and test recurring off-VM backups. Hetzner server snapshots
  do not include attached volumes.

## Volume configuration

| | |
|---|---|
| Size | `hermes_data_volume_size`, default 50 GB (10–10240 GB, whole GB) |
| Filesystem | ext4, formatted once by the API at creation |
| Mount | `/home/hermes/.hermes`, via `/etc/fstab` |
| Device | `tofu output hermes_data_volume_device`, e.g. `/dev/disk/by-id/scsi-0HC_Volume_123456` |
| Protection | `delete_protection = true`; `tofu destroy` fails until it is removed |

## Mount

The volume is attached and formatted when Terraform creates it, but it is not
automounted. Add the fstab entry on the VM, using the device from the output:

```fstab
/dev/disk/by-id/scsi-0HC_Volume_<ID> /home/hermes/.hermes ext4 defaults,nofail,x-systemd.device-timeout=10s 0 2
```

`nofail` keeps the VM bootable when the volume is unavailable, but also lets
boot proceed without waiting for the mount. With linger enabled, the `hermes`
user manager can otherwise start too early. On this VM `id -u hermes` should
report `1000`; if it differs, use the actual UID here and in the runtime paths
throughout the runbook. After editing fstab, install this **system** drop-in
and reload the system manager as root:

```bash
install -d /etc/systemd/system/user@1000.service.d
cat > /etc/systemd/system/user@1000.service.d/hermes-volume.conf <<'EOF'
[Unit]
After=home-hermes-.hermes.mount
EOF
systemctl daemon-reload
```

The fstab entry queues the mount at boot; `After=` makes the user manager wait
for that job to finish without requiring it to succeed. In the **user**
manager, guard each service against starting on the unmounted path:

```bash
runuser -u hermes -- env HOME=/home/hermes bash -c '
  for unit in hermes-gateway docker syncthing; do
    install -d -m 755 "$HOME/.config/systemd/user/${unit}.service.d"
    cat > "$HOME/.config/systemd/user/${unit}.service.d/volume.conf" <<EOF
[Unit]
ConditionPathIsMountPoint=/home/hermes/.hermes
EOF
  done
'
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user daemon-reload
```

The user manager cannot order its services against the system manager's fstab
mount job. The condition is a guard, not a wait or retry mechanism. If the
volume fails to mount at boot, fix the mount, verify the expected device is
mounted, then start the three services manually in step 6's order.

`docker.service` is included because the agent container bind-mounts paths
inside `.hermes`; `syncthing.service` keeps its config, index, and device
identity there, so starting it on an empty tree would mint a new identity.

## Reattaching a populated volume

Treat the retained volume as the source of truth. Verify its identity and
attachment, recreate the `hermes` account with the original numeric UID
and GID, and keep the services stopped while setting up the mount. If
bootstrap created a new `.hermes` tree on the root disk, move it aside to
an unused path before creating the empty root-owned mountpoint. Configure
fstab and the drop-ins from [Mount](#mount), mount the retained volume
directly at `/home/hermes/.hermes`, then verify the device, ownership and
existing state before starting the services. **Do not format the volume or
run either migration rsync from the rebuilt VM.**

## Moving the existing data (one-time)

First check `df -h /`, `lsblk -f`, and
`findmnt --mountpoint /home/hermes/.hermes` on the VM. If the expected volume
is already mounted there, do not repeat the migration. If another filesystem
is mounted there, stop and investigate. Before moving data, make a verified
off-VM file-level backup of `.hermes` (use a consistent backup of SQLite and
other live state, or quiesce the writers while backing up). A Hetzner server
snapshot does not back up the attached volume.

Run the host steps as root in the same Bash session inside `tmux` or `screen`
over Tailscale. Stop on unexpected output or command errors. The bulk copy
runs while the agent is live; allow downtime for the final checksummed sync,
verification, and swap. Have `rsync` and `lsof` available on the VM before
starting.

**1. Identify the already-provisioned volume from the operator machine.**

```bash
tofu -chdir=terraform/hermes output -raw hermes_data_volume_device
```

If the volume has not been provisioned, review a plan for the intended
attachment before applying. Do not reformat an existing volume.

**2. Mount at a staging point and bulk-copy (on the VM).** Check that
`lsblk -f` shows ext4 and confirm the device ID before running the copy.

```bash
VOL_DEVICE="/dev/disk/by-id/scsi-0HC_Volume_<ID>"   # from the output above
lsblk -f "$VOL_DEVICE"

verify_volume_mount() {
  local expected actual
  expected=$(lsblk -dnro MAJ:MIN "$VOL_DEVICE") || return 1
  actual=$(findmnt -nro MAJ:MIN --mountpoint "$1") || return 1
  [[ -n "$expected" && "$expected" == "$actual" ]]
}

verify_migration_source() {
  [[ -d /home/hermes/.hermes && ! -L /home/hermes/.hermes &&
     -f /home/hermes/.hermes/state.db &&
     ! -e /home/hermes/.hermes.pre-volume &&
     ! -L /home/hermes/.hermes.pre-volume ]] &&
    ! mountpoint -q /home/hermes/.hermes
}

(
  set -e
  verify_migration_source
  mkdir -p /mnt/hermes-vol
  mount "$VOL_DEVICE" /mnt/hermes-vol
  verify_volume_mount /mnt/hermes-vol
  existing=$(find /mnt/hermes-vol -mindepth 1 -maxdepth 1 ! -name lost+found -print -quit)
  if [[ -n "$existing" ]]; then
    printf 'Stop: staging volume already contains data: %s\n' "$existing" >&2
    exit 1
  fi
  rsync -aHAX --numeric-ids --info=progress2 \
    /home/hermes/.hermes/ /mnt/hermes-vol/
)
```

The first pass can be inconsistent (`state.db` is being written); the second
pass reconciles it once all writers are stopped. If the first pass was
interrupted, proceed to the freeze and final sync only after confirming the
volume contains **only** that partial copy and the original root-disk tree
is still authoritative. If either is uncertain, stop and preserve both.
If `.hermes.pre-volume` exists, do not restart the copy steps: inspect the
mount and use the swap or rollback steps to recover.

**3. Stop all writers.**

Record which Docker containers are running so you can restore them. Stop the
gateway first, explicitly stop any remaining containers, then stop Docker
and Syncthing. Stop `docker.socket` too if installed, to prevent socket
activation during the cutover.

```bash
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop hermes-gateway.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  DOCKER_HOST=unix:///run/user/1000/docker.sock docker ps
# stop anything still listed, then stop docker.socket if present:
# runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
#   systemctl --user stop docker.socket
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop docker.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop syncthing.service

lsof +D /home/hermes/.hermes
```

`syncthing` runs with `--home=/home/hermes/.hermes/.config/syncthing`, so it is
a writer too. Confirm the three services are inactive and investigate any
open files or scan errors from `lsof` before continuing. Use `lsof +D`, not
`fuser -m` here: before the swap, `fuser -m` checks the entire root filesystem.

On this VM, also check for an alternate `hermes-syncthing.service` and stale
`hermes-worker-cron-*.scope` units with `op daemon` processes. Both held files
open during the cutover. The alternate Syncthing unit uses the same data
directory as `syncthing.service`. Do not run both.

The containers must be stopped before the swap: they bind-mount many paths
inside `.hermes` and would keep writing to the hidden, old directory.

**4. Final delta and verification.**

```bash
(
  set -e
  verify_migration_source
  verify_volume_mount /mnt/hermes-vol
  rsync -aHAXc --numeric-ids --delete --info=progress2 \
    /home/hermes/.hermes/ /mnt/hermes-vol/
  rsync -aHAXcn --numeric-ids --delete --itemize-changes \
    /home/hermes/.hermes/ /mnt/hermes-vol/
)
```

Proceed only if both commands succeed and the dry run reports no changes.
`--delete` removes entries not in the source, so use it only on the staged
copy from step 2. Checksums catch content differences that size and timestamps
can miss.

**5. Swap the mount.**

```bash
(
  set -e
  verify_migration_source
  verify_volume_mount /mnt/hermes-vol
  umount /mnt/hermes-vol
  mv -T /home/hermes/.hermes /home/hermes/.hermes.pre-volume
  install -d -m 700 -o root -g root /home/hermes/.hermes
)
```

Only after that block succeeds, back up `/etc/fstab`, then add the fstab
entry and both sets of drop-ins from [Mount](#mount), including the reloads.
Mount and verify before starting anything:

```bash
(
  set -e
  mount /home/hermes/.hermes
  verify_volume_mount /home/hermes/.hermes
  findmnt -no SOURCE,FSTYPE,SIZE --mountpoint /home/hermes/.hermes
  chown hermes:hermes /home/hermes/.hermes
  chmod 700 /home/hermes/.hermes
  runuser -u hermes -- test -r /home/hermes/.hermes/state.db
)
```

The bare mountpoint is root-owned so the `hermes` user can't write there
when the volume is absent. Ownership changes above affect the mounted
filesystem, not the directory underneath it.

**6. Start and verify.**

If `docker.socket` was active before cutover and you stopped it, start it
again before starting Docker.

```bash
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start syncthing.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start docker.service
# Restart any previously running standalone containers that did not come
# back automatically (for example, a manually stopped camofox).
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start hermes-gateway.service

runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user is-active syncthing.service docker.service hermes-gateway.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  journalctl --user -u hermes-gateway -n 100 --no-pager
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  DOCKER_HOST=unix:///run/user/1000/docker.sock docker ps
```

Check Syncthing's device identity and sync health, compare the running
containers to the pre-cutover list, and send the agent a message. Reboot
and verify the expected mount, all three active units, and application
health again **without** manually starting anything.

**7. Clean up.**

Only after the unattended reboot check, a day of normal operation, and a
verified off-VM backup of the migrated data, remove the old copy on the
root disk. Reconfirm that `.hermes` is on the expected volume and
`.hermes.pre-volume` is the old root-disk directory before deleting it.

```bash
rm -rf /home/hermes/.hermes.pre-volume
df -h /
```

**Rollback.** Until the old copy is deleted, you can restore the pre-cutover
tree. It does not include writes made after cutover. If there have been writes,
stop all writers as in step 3 and preserve the volume's newer data separately
before restoring the old tree. Do not reverse-sync onto the nearly full
root disk without checking capacity and deciding which data to retain.

With all writers stopped, stop on any error. If the initial mount never
succeeded, skip `umount` only after confirming nothing is mounted at the
target. If the old tree was never renamed, leave it in place and only undo
the fstab and drop-in changes that were actually made.

```bash
(
  set -e
  test -d /home/hermes/.hermes.pre-volume
  test ! -L /home/hermes/.hermes.pre-volume
  if mountpoint -q /home/hermes/.hermes; then
    verify_volume_mount /home/hermes/.hermes
    umount /home/hermes/.hermes
  fi
  if [[ -e /home/hermes/.hermes || -L /home/hermes/.hermes ]]; then
    rmdir /home/hermes/.hermes
  fi
  mv -T /home/hermes/.hermes.pre-volume /home/hermes/.hermes
)
```

After restoring the old tree, remove the cutover fstab entry, the system
`hermes-volume.conf` drop-in, and each user `volume.conf` drop-in added at
cutover (including the guard on `hermes-syncthing.service`, if present).
Run `systemctl daemon-reload` as root and `systemctl --user daemon-reload`
as `hermes` (with the runtime directory shown above). Restart any Docker
socket stopped for cutover, then restart and verify the services and
containers as in step 6, this time against the restored root-disk tree.

## Growing the volume

Volumes grow online and never shrink. Bump `hermes_data_volume_size` in
`terraform.tfvars` and apply on the operator machine:

```bash
tofu -chdir=terraform/hermes apply
```

Then grow the filesystem on the VM:

```bash
resize2fs "/dev/disk/by-id/scsi-0HC_Volume_<ID>"
df -h /home/hermes/.hermes
```

`resize2fs` works on the mounted ext4 filesystem; there is no partition table
on a volume.

## Teardown

`delete_protection = true` means `tofu destroy` stops at the volume instead of
deleting the agent's data. To tear down deliberately:

1. Set `delete_protection = false` in `terraform/hermes/volume.tf`.
2. `tofu apply` from `terraform/hermes`.
3. `tofu destroy` from `terraform/hermes`.

Step 3 deletes the volume and everything on it. Hetzner server backups and
snapshots do **not** include attached volumes, so if the agent state matters,
take a file-level backup before removing the protection. No recurring backup of
`.hermes` exists today; add one (restic/Borg to the homelab or a Storage Box)
before treating the volume as the only copy.
