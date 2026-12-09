# Hermes VM bootstrap: service user + rootless Docker

Date: 2026-11-19
Host: `hermes` (100.125.19.33), Ubuntu 26.04.1 LTS, cx23 in `hel1`,
image `ubuntu-26.04` — all from `terraform/hermes`.
Scope: manual steps after `tofu apply`. Terraform still stops at "VM exists
and is on the tailnet"; nothing here is in state.

Why this shape: see [`hermes-agent-docker-vps.md`](hermes-agent-docker-vps.md)
for the comparison of native vs container deployments and the rule that a
non-root account is only a boundary while it has neither sudo nor access to a
root-owned Docker daemon.

## Result

| Thing | Value |
|---|---|
| Service account | `hermes` (uid/gid 1000), shell `/bin/bash`, **not** in `sudo` |
| Docker | Engine 29.10.0, **rootless**, daemon owned by `hermes` |
| Socket | `/run/user/1000/docker.sock` (CLI context `rootless`) |
| Unit | `~hermes/.config/systemd/user/docker.service`, wanted by `default.target` |
| Boot | `loginctl enable-linger hermes` — starts without any login |
| Rootful daemon | installed but `docker.service`, `docker.socket`, `containerd.service` all disabled |
| AppArmor | left at Ubuntu's default `kernel.apparmor_restrict_unprivileged_userns=1` |

Consequence for Hermes: `terminal.backend: docker` works with no extra
environment, and container-root maps to host `hermes`, so bind-mount writes
come out owned by `hermes` with no `docker_run_as_host_user` needed.

## Steps

Run as root over Tailscale SSH (`ssh root@hermes`).

```bash
# 1. Service account. adduser allocates the subuid/subgid ranges from
#    /etc/login.defs (65536 each) — required by rootless.
adduser --disabled-password --gecos "" --shell /bin/bash hermes
grep -E '^hermes:' /etc/subuid /etc/subgid   # must both show 100000:65536

# 2. Rootless prerequisites (uidmap supplies newuidmap/newgidmap).
apt-get update
apt-get install -y ca-certificates curl gnupg uidmap slirp4netns \
  fuse-overlayfs dbus-user-session

# 3. Docker apt repo — the distro's docker.io ships no rootless extras.
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
cat >/etc/apt/sources.list.d/docker.sources <<'EOF'
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: resolute
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
EOF

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io \
  docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras

# 4. Only rootless runs. Disable the rootful daemon the package started;
#    otherwise a future docker-group add would be silent root.
systemctl disable --now docker.service docker.socket containerd.service
rm -f /var/run/docker.sock   # stopping the socket unit can leave a dangling file

# 5. Lingering user manager, then the rootless setup as hermes.
loginctl enable-linger hermes
uid=$(id -u hermes)
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/$uid HOME=/home/hermes \
  PATH=/usr/bin:/bin dockerd-rootless-setuptool.sh install

# 6. Make the socket explicit for systemd user units (the gateway), not just
#    for shells that happen to inherit the CLI context.
install -d -o hermes -g hermes -m 700 /home/hermes/.config/environment.d
echo "DOCKER_HOST=unix:///run/user/$uid/docker.sock" \
  >/home/hermes/.config/environment.d/90-docker-rootless.conf
chown hermes:hermes \
  /home/hermes/.config/environment.d/90-docker-rootless.conf

# 7. Start it and verify.
runuser -u hermes -- env XDG_RUNTIME_DIR=/run/user/$uid \
  systemctl --user enable --now docker.service
```

## Verification

```bash
uid=$(id -u hermes)
# rootless, not rootful
su -s /bin/bash hermes -c 'docker info --format "{{.ServerVersion}} {{.SecurityOptions}}"'
#   => 29.10.0 [name=seccomp,profile=builtin name=rootless name=cgroupns]
su -s /bin/bash hermes -c 'docker run --rm alpine echo alive'
# no sudo
su -s /bin/bash hermes -c 'sudo -n true'; echo $?        # => 1
# boot path: a cold user manager starts the daemon with no login
systemctl stop user@$uid.service && systemctl start user@$uid.service
sleep 5
su -s /bin/bash hermes -c 'docker run --rm alpine echo alive'
```

`systemctl is-enabled user@1000.service` reports `static` — that is expected;
lingering is what pulls the unit in at boot. Do not use
`loginctl terminate-user hermes` to test this: it also kills the user manager,
which is not what logout or reboot does.

## Notes and gotchas

- **Do not add `hermes` to the `docker` group.** The rootful socket is
  `root`-equivalent; membership would cancel the point of this setup.
- **AppArmor userns restriction stays enabled.** Rootless works on this image
  with `kernel.apparmor_restrict_unprivileged_userns=1`; do not blanket-disable
  it (`sysctl -w ...=0`) as generic Ubuntu 24.04 advice suggests.
- **`sudo apt install` inside the sandbox will not work.** Sandbox containers
  run with capabilities dropped and `no-new-privileges`; bake extra tools into
  an image and set `terminal.docker_image`.
- **Leave the sandbox egress proxy off for now.** On rootless Docker the proxy
  binds `127.0.0.1` while sandboxes address `host.docker.internal`, so sandbox
  traffic is refused
  ([#106909](https://github.com/NousResearch/hermes-agent/issues/106909)).
  Test before enabling it.
- **Rebuild = redo this file.** None of it is in Terraform, so a `tofu destroy`
  plus apply loses it. Consider extending `user_data` if that becomes routine.
  The data-volume mount is a separate manual step — see
  [`hermes-data-volume.md`](hermes-data-volume.md).
- Rootful `containerd` is disabled too; rootless spawns its own under
  `user@1000.service`.
- **sshd still says `passwordauthentication yes`** (Hetzner image default).
  Inert on this box — every account in `/etc/shadow` is locked, and the
  zero-rule firewall blocks public inbound anyway — but flipping it to `no`
  is free hardening if the firewall ever gains a rule.
