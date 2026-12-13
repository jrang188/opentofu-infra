# Hermes data volume

`/home/hermes/.hermes` holds the agent's state, sandboxes, tools, and cache; it
is the part of the VM that keeps growing. It lives on a dedicated Hetzner Cloud
Volume instead of the 38 GB root disk, so capacity can be added without buying
a larger server type (and the RAM/CPU that comes with it).

Terraform owns the volume — `hcloud_volume.hermes_data` in
`terraform/hermes/volume.tf` — including creation, attachment, formatting, size,
and delete protection. Everything below (the mount, the systemd ordering, and
the one-time data move) is host configuration done by hand, like the rootless
Docker setup in [`hermes-vm-bootstrap.md`](hermes-vm-bootstrap.md). Redo it after
a server rebuild.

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

`nofail` keeps the VM bootable when the volume is unavailable. The gateway must
not start against the empty mountpoint, though — its `ExecStart` binary and all
of its state live on the volume — so every unit that lives inside `.hermes` is
gated on the mount:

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

`ConditionPathIsMountPoint`, not `RequiresMountsFor`: a *user* manager has no
`.mount` units to order against, so `RequiresMountsFor` is accepted and silently
ignored. Linger is enabled on this VM (`loginctl show-user hermes -p Linger` →
`yes`), so these units do start at boot; the condition leaves them inactive
instead of running against an empty directory.

`docker.service` is included because the agent container bind-mounts paths
inside `.hermes`; `syncthing.service` keeps its config, index, and device
identity there, so starting it on an empty tree would mint a new identity.

## Moving the existing data (one-time)

Do this in the same maintenance window as `tofu apply`: the volume starts
billing as soon as it exists, and the agent keeps writing to the root disk
until the swap. The bulk copy runs while the agent is live; the actual outage
is the final delta plus the swap, typically 1–3 minutes.

Run the copy inside `tmux` or `screen` so a Tailscale disconnect does not kill
it.

**1. Apply on the operator machine and note the device.**

```bash
tofu -chdir=terraform/hermes apply
tofu -chdir=terraform/hermes output -raw hermes_data_volume_device
```

**2. Mount at a staging point and bulk-copy (on the VM).**

```bash
VOL_DEVICE="/dev/disk/by-id/scsi-0HC_Volume_<ID>"   # from the output above
lsblk "$VOL_DEVICE"
mkdir -p /mnt/hermes-vol
mount "$VOL_DEVICE" /mnt/hermes-vol

rsync -aHAX --numeric-ids --delete --info=progress2 \
  /home/hermes/.hermes/ /mnt/hermes-vol/
```

The first pass can be inconsistent (`state.db` is being written); the second
pass below fixes it.

**3. Freeze the agent and Docker.**

```bash
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop hermes-gateway.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  DOCKER_HOST=unix:///run/user/1000/docker.sock docker ps
# stop anything still listed, then:
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop docker.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop syncthing.service

fuser -vm /home/hermes/.hermes   # no output = nothing left writing to it
```

`syncthing` runs with `--home=/home/hermes/.hermes/.config/syncthing`, so it is
a writer too — leaving it up makes the `fuser` check fail and the delta never
converge.

The containers must be stopped before the swap: they bind-mount many paths
inside `.hermes` and would keep writing to the hidden, old directory.

**4. Final delta and verification.**

```bash
rsync -aHAX --numeric-ids --delete --info=progress2 \
  /home/hermes/.hermes/ /mnt/hermes-vol/
rsync -aHAXn --numeric-ids --delete --itemize-changes \
  /home/hermes/.hermes/ /mnt/hermes-vol/   # dry run: no output = identical

chown hermes:hermes /mnt/hermes-vol
chmod 700 /mnt/hermes-vol
```

**5. Swap the mount.**

```bash
umount /mnt/hermes-vol
mv /home/hermes/.hermes /home/hermes/.hermes.pre-volume
mkdir /home/hermes/.hermes
chown hermes:hermes /home/hermes/.hermes
chmod 700 /home/hermes/.hermes
# add the fstab entry and the three systemd drop-ins from "Mount" now
mount /home/hermes/.hermes

findmnt -no SOURCE,FSTYPE,SIZE /home/hermes/.hermes   # the volume, ext4, ~49G
stat -c '%U:%G %a' /home/hermes/.hermes               # hermes:hermes 700
ls /home/hermes/.hermes/state.db
```

**6. Start and verify.**

```bash
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start syncthing.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start docker.service
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start hermes-gateway.service

runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  journalctl --user -u hermes-gateway -n 100 --no-pager
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  DOCKER_HOST=unix:///run/user/1000/docker.sock docker ps
```

Send the agent a message, then reboot once at a convenient time and re-check
the mount and all three units. That is the real test of the fstab and the
drop-ins.

**7. Clean up.**

After a day of normal operation, remove the old copy on the root disk:

```bash
rm -rf /home/hermes/.hermes.pre-volume
df -h /
```

**Rollback.** Until the old copy is deleted:

```bash
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user stop hermes-gateway.service docker.service
umount /home/hermes/.hermes
rmdir /home/hermes/.hermes
mv /home/hermes/.hermes.pre-volume /home/hermes/.hermes
# remove the fstab entry, then:
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user start docker.service hermes-gateway.service
```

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
