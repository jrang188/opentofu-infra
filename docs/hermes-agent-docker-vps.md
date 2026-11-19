# Hermes Agent on a VPS: Docker backend vs full container

Date: 2026-11-18
Scope: research note for the tailnet-only Hetzner VM in `terraform/hermes/`.
No Terraform or host changes are implied; the agent install is a manual
post-apply step.

Checked against: Hermes Agent v0.23.2 (released 2026-11-16), the published
docs, and the `main` source tree at the time of writing.

## Short answer

For this VM — one small, single-purpose Hetzner box with no public inbound
and Tailscale as the only transport — the simplest setup that matches what
experienced users actually run is:

1. Install Hermes **natively** as a dedicated non-root `hermes` user.
2. Run the gateway as that user's systemd service:
   `hermes gateway install`, plus `loginctl enable-linger hermes`.
3. Start with `terminal.backend: local`. The VM is the sandbox. A Nous team
   commenter puts it plainly: "a dedicated VPS is already the sandbox."
4. If you later want command-level isolation from the host, add Docker Engine
   and switch only the **terminal backend** to `docker`. Do not put Hermes
   itself in a container just for safety.
5. Run Hermes **inside Docker** only if you need image pinning/reproducibility
   or several gateways on one host. Then keep the data path identical inside
   and out (`/opt/data:/opt/data`) and do not mount the Docker socket unless
   you actually need the Docker terminal backend.

The important distinction: a container around Hermes is not a security
boundary if you then hand it the host Docker socket. At that point the agent
can control the host daemon, which is root-equivalent.

## The two Docker options are not the same

The official docs call these out as "two distinct ways Docker intersects with
Hermes Agent" ([Docker setup][docker-docs]):

| | Hermes runs in | Agent commands run in | Needs Docker socket | What it protects |
|---|---|---|---|---|
| **Docker terminal backend** | Host | Sandbox container (persistent by default) | Hermes needs daemon access; no socket mount into the sandbox | Separates terminal commands from the host, subject to mounts and runtime permissions |
| **Full Docker deployment** | A container | Inside the same container (`local` backend) | No | The host from the whole Hermes process |
| **Full Docker + Docker backend** | A container | A sibling sandbox container via the host daemon (DooD) | Yes | The host from the agent's shell, but not from the socket |

"DooD" is Docker-outside-of-Docker: the Hermes container asks the host daemon
to start the sandbox. The image anticipates this pattern (Docker CLI plus the
socket-GID hook), but it is the most fragile and the least isolated
combination.

## What people actually run

These are first-person reports, not vendor recommendations. They are useful
because they show where the friction actually appears.

### Native install on a dedicated VPS (recurring in the reports)

- A commenter flaired **Nous Team** (`u/Mean-Loquat-7982`) runs Hermes as a
  dedicated user, with no sudo by default and a short sudoers allowlist for
  routine service/package tasks. The gateway is a service owned by that same
  user (`hermes gateway install`), and all profiles share the one Linux user.
  On Docker: "the docker terminal backend is the right tool when the host is
  your laptop and you want the agent kept off it; a dedicated VPS is already
  the sandbox." Local terminal on the host is used, with approvals and deny
  rules still active ([comment][nous-team]).
- `u/guidsen15` runs a $5/month Hetzner VPS with Tailscale and a dedicated
  Hermes user, "just simple and no Docker" ([comment][guidsen]).
- `u/orthogonal-ghost` runs on Hetzner with a non-root `hermes` user that has
  sudo, root SSH disabled, and password authentication disabled
  ([comment][orthogonal]).
- `u/Acrobatic-Self2850` runs a VPS "purely for Hermes" with a user and set
  permissions ([comment][acrobatic]).
- Other users report no Docker at all: `u/joey2scoops` calls it "unnecessary
  complication" ([comment][joey]), and `u/Jumpy-Operation-4615` runs on old
  laptops/Ubuntu/Tailscale with no Docker ([comment][jumpy]).

The common shape is: dedicated machine, dedicated user, Tailscale, user
systemd service, local terminal. The agent can manage its own host, and there
is only one permission model to debug.

### Full container or rootless container

- `u/viky_shetye` runs Hermes in Docker with a dedicated `~/.hermes-docker`
  mounted at `/opt/data`, no host filesystem mount, gateway/dashboard ports
  mapped, and Hermes Desktop connected through the remote gateway. The post is
  explicit that "Docker doesn't magically make an AI agent secure"; it limits
  what the agent can reach if something goes wrong ([post][viky]).
- `u/ElectronicAd4565` runs an Ubuntu VPS instance in Docker because they plan
  to host multiple gateways on one server ([comment][electronic]).
- `u/digitalmahdi` runs Docker on a VPS and an LXC container on the desktop
  ([comment][digitalmahdi]).
- A detailed first-person guide runs the whole Hermes container in **rootless
  Podman** on Arch, with one writable workspace mount, no Docker/Podman socket,
  `--userns=keep-id:uid=10000,gid=10000`, and a systemd user service with
  linger. It deliberately keeps `terminal.backend: local` **inside** the
  container and says not to configure the Docker backend, because that would
  require handing back a container runtime ([Medium guide][medium-podman]).
- `u/TransportationLow130` tried native on a Raspberry Pi, moved to Docker to
  match a container-based stack, then moved back to native because host access
  and updates were harder in the container ([comment][transportation]).

The container pattern makes sense when the host is shared, when you need
several gateways, or when you want image pinning. It costs host access and
adds update/permission work.

### Root or YOLO on a dedicated box

- `u/p_viljaka` gives Hermes a dedicated Linux VPS with full root/sudo
  ([comment][viljaka]).
- `u/MikeSpecter` started with a root install ("agent owns the VPS"), tried
  non-root/containers, found that every step broke something, and went back to
  root with host-level hardening around the gateway ([comment][mikespecter]).
- `u/manwelI` moved from Docker to bare metal on a rented VPS, then the agent
  deleted itself and most of the system during a coding task. Their conclusion
  was that you should not change things you do not understand
  ([comment][manwel]).

This is a real pattern, not a recommendation. If you choose it, the VM
boundary, provider snapshots, and backups are the actual safety net.

## Docker socket and permissions

Mounting `/var/run/docker.sock` into a container gives that container control
of the host Docker daemon. Docker's own security docs say only trusted users
should control the daemon, because a container can be given the host
filesystem and alter it without restriction ([Docker Engine security][docker-sec]).
For practical purposes, socket access is root-equivalent on the host.

What the Hermes image does now:

- The image ships the Docker CLI "so agents running inside the container can
  drive the host's Docker daemon (bind-mount `/var/run/docker.sock` to opt
  in)" ([Dockerfile docs][docker-docs]).
- The s6 stage2 hook detects a bind-mounted socket, reads its GID, creates a
  matching `/etc/group` entry if needed, and adds `hermes` to it. The hook
  explicitly says `docker run --group-add <gid>` alone is **not** sufficient
  with the s6 privilege drop, because `s6-setuidgid` calls `initgroups()` and
  rebuilds the supplementary group list from `/etc/group`
  ([`stage2-hook.sh`][stage2]).
- The socket-permission failure tracked in
  [#16703][issue-16703] was fixed by #34407 in v2026.5.29, according to
  [#40368][issue-40368].

What still bites:

- **The setup guide is incomplete.** The Dockerfile section mentions the
  socket, but the documented `docker run` and Compose examples do not mount
  it, while the gateway's API-server warning recommends
  `terminal.backend: docker` when the API is network-accessible.
  Following that advice on the documented deployment fails with "Cannot
  connect to the Docker daemon". This is open as
  [#142256][issue-142256] (opened 2026-10-20, still open at the time of
  writing).
- **Host path translation.** When Hermes runs in a container and uses the host
  socket, the sandbox is a **sibling** container. Hermes generates bind-mount
  sources from its in-container `HERMES_HOME` (for example
  `/opt/data/sandboxes/...`), but the host daemon resolves those paths on the
  host. If the host path is not also `/opt/data`, the sandbox gets empty
  mounts. This is open as [#40368][issue-40368] (DooD/Unraid) and
  [#50798][issue-50798] (docker-compose self-host); the DinD sidecar variant is
  [#84335][issue-84335].
- A source search on `main` found no `docker_host_data_root`-style path
  translation setting. The practical workaround is to make the host path and
  the container path identical (`-v /opt/data:/opt/data`), or to run Hermes
  natively.

Practical rules if you use the socket:

- Only mount it if you accept that the agent can control the host daemon.
- Do not add `--privileged`, and do not add broad host mounts to "make it
  work".
- Use the image's socket-GID handling; do not rely on `group_add` alone.
- Prefer a single-purpose host where the blast radius is the VM, not your
  laptop or a shared NAS.

## Rootless

Rootless is not a single thing; the runtime matters.

**Rootless Docker.** The daemon and containers run in a user namespace, so
there is no root-owned daemon ([Docker rootless docs][docker-rootless]).
Hermes can find the CLI, but support is partial:

- The Docker backend probes cgroup limits with a throwaway container and
  skips `--cpus`/`--memory`/`--pids-limit` when the controllers are not
  delegated. The source comment names "unprivileged LXCs, rootless" as the
  reason ([`docker.py`][docker-py]).
- The file-ownership handback is skipped when `docker info` reports `rootless`
  or `userns`, because chowning to the host UID would map to a subordinate ID
  ([`docker_ownership.py`][docker-ownership]).
- If the egress proxy is enabled, rootless Docker has an open bug: iron-proxy
  binds to `127.0.0.1`, while sandboxes use `host.docker.internal:9090`
  (`172.17.0.1`), so every sandbox network call is refused
  ([#106909][issue-106909], open; related [#81281][issue-81281]).
- There is no explicit "rootless Docker is supported" statement in the Hermes
  docs. Treat it as "works for basic cases, test before relying on it."

**Rootless Podman.** Podman is documented as supported out of the box: set
`HERMES_DOCKER_BINARY=podman` (or a full path) when both are installed
([configuration docs][config-docs]). Podman support for the container backend
was requested in [#4084][issue-4084] and closed in April 2026. However, a
source search on `main` found no `--userns`/`keep-id` handling, so rootless
Podman users must supply it themselves (the Medium guide above sets it at the
pod level; `terminal.docker_extra_args` is the Hermes-level escape hatch).
Expect cgroup limits to be skipped in the same way as rootless Docker.

**Rootful Docker on a single-purpose VM.** This is the least surprising path
if you accept that docker-group membership is root-equivalent. It is not the
majority pattern; most "agent manages the box" reports run natively.

**A rootless container does not fix a mounted rootful socket.** If you run
Hermes in rootless Podman but mount a rootful Docker socket, you have given
the container host-root through the socket. Choose one model.

## Mounts and ownership

- `/opt/data` is the single source of truth for config, `.env`, sessions,
  memories, skills, logs, and the SQLite `state.db` ([Docker docs][docker-docs]).
- On Linux, a named volume or a normal ext4 bind mount is fine. Avoid NFS,
  CIFS/SMB, sshfs, virtiofs, and 9p for `state.db`; Hermes detects some of
  these and falls back to rollback journal mode, but a native volume is
  simpler and supports WAL normally.
- `terminal.docker_volumes` uses ordinary `host:container[:ro]` syntax. The
  host path is resolved by the Docker daemon, not by Hermes. Use `:ro` for
  data the agent should read but not edit.
- `terminal.docker_mount_cwd_to_workspace` defaults to `false`. Turning it on
  bind-mounts the launch directory at `/workspace`; that is convenient for a
  project workspace, but it also exposes that directory to every command.
- Hermes automatically mounts the skills directory and skill-declared
  credential files read-only into the sandbox. Do not add `$HOME`, `/`, or a
  Docker socket to `docker_volumes` as a shortcut.
- By default the sandbox runs as root, so files written into bind mounts are
  root-owned on the host. `terminal.docker_run_as_host_user: true` appends
  `--user $(id -u):$(id -g)`, which fixes ownership but prevents `apt install`
  and writes to root-owned paths such as `/root/.npm`; use a base image whose
  `HOME` is owned by a non-root user if you need both
  ([configuration docs][config-docs]).
- For the **Hermes container itself**, do not use
  `docker run --user <host-uid>:<host-gid>`. The s6 stage2 hook rejects an
  arbitrary non-hermes UID because the bootstrap needs root to remap UIDs and
  fix volume ownership. Use `HERMES_UID`/`HERMES_GID` (or the `PUID`/`PGID`
  aliases) instead ([`stage2-hook.sh`][stage2]).
- On a 4 GB VM, keep the sandbox small: `container_memory: 2048`,
  `container_cpu: 1`, and a plain Python/Node image rather than the desktop
  sandbox image. Chromium is the memory-hungry part.

## Does Hermes need sudo?

No. The docs publish a "non-sudo / system service user install": the installer
runs as the intended service user and everything it owns — home, tool store,
config, launcher — belongs to that user ([installation docs][install]). The
gateway is a **user** systemd service, so `hermes update` can restart it with no
privileges; a `--system` unit needs root for every restart, which is the wrong
trade on a headless VM ([gateway commands][gateway-cmds]). Only two one-time
admin actions exist: installing source-build/Chromium prerequisites, and
`loginctl enable-linger`.

When "it needs a dependency", there are three tiers:

| Dependency | Installed by | Needs host root? |
|---|---|---|
| Python/Node packages for Hermes itself | Hermes, into its own venv/tool store | No |
| A system package the *host* gateway needs (e.g. ffmpeg, Chromium libs) | Operator, once, via `apt` | Yes, once |
| A tool only the agent's shell needs | Baked into the `docker_image` you point the backend at | No at runtime |

Do not plan on `apt install` inside the hardened sandbox: terminals run with
capability drops and `no-new-privileges` ([`docker.py`][docker-py]), `--user`
mode explicitly cannot apt-install ([configuration docs][config-docs]), and the
Docker guide says the runtime user cannot install system APT packages — system
dependencies belong in a derived image ([Docker setup][docker-docs]). Settle
that by building an image with the tool and setting `terminal.docker_image`.

If you ever do decide the agent must run privileged host commands, make it an
explicit choice with a narrow `sudoers` allowlist for named commands (for
example only `systemctl restart hermes-gateway`), and record that the account is
then root-equivalent by design.

## Recommendation for `terraform/hermes`

This stays a manual post-apply step; nothing here changes Terraform.

### Option A — native, local backend (recommended first)

1. Create a dedicated `hermes` user; keep root SSH disabled. Tailscale SSH is
   the only remote path anyway.
2. As `hermes`, run the official installer and `hermes setup`.
3. `hermes gateway install`; then `sudo loginctl enable-linger hermes` so the
   user service survives logout/reboot.
4. Keep `terminal.backend: local`. Add `approvals.deny` rules and keep
   `approvals.cron_mode` / `approvals.unattended_mode` at `deny` unless you
   have a reason not to.
5. Take a Hetzner snapshot before giving the agent broad host access, and keep
   periodic `~/.hermes` backups.

**Be honest about the boundary.** If the agent must run `apt`, `systemctl`,
and Docker unattended, a `hermes` user with NOPASSWD sudo or docker-group
access is effectively root. Either accept that and treat the VM as
snapshot-backed/disposable, or keep the user non-root and limit what the agent
is asked to do. A non-root account is not a security boundary once you hand it
sudo or the Docker socket.

### Option B — native + Docker terminal backend

Done on the VM on 2026-11-19 — see
[`hermes-vm-bootstrap.md`](hermes-vm-bootstrap.md) for the exact steps and
verification output.

Use this when you want to keep the agent's terminal commands away from the
host by default, while running the gateway natively.

- Install Docker Engine from Docker's apt repository, not the snap. Snap
  Docker's AppArmor confinement forces `docker_snap_compat`, which drops
  `--init` and `no-new-privileges` ([configuration docs][config-docs]).
- Try rootless Docker under `hermes` first; verify the gateway sees the
  rootless Docker context or set `DOCKER_HOST` in its service environment.
  Adding `hermes` to the rootful `docker` group instead gives the gateway
  host-root-equivalent access, even if the terminal sandbox has no socket.
- Minimal config:

```yaml
terminal:
  backend: docker
  docker_image: "nikolaik/python-nodejs:python3.13-nodejs26"
  docker_run_as_host_user: true
  docker_mount_cwd_to_workspace: false
  container_cpu: 1
  container_memory: 2048
  docker_volumes:
    - "/home/hermes/work:/workspace/work"
```

Start without `docker_run_as_host_user` if the agent needs to install system
packages inside the sandbox; the ownership trade-off is documented above.

### Option C — Hermes in Docker

Only for image pinning or multiple gateways. Keep it boring:

```bash
sudo mkdir -p /opt/data
sudo chown "$(id -u):$(id -g)" /opt/data

docker run -d --name hermes --restart unless-stopped \
  -v /opt/data:/opt/data \
  -e HERMES_UID="$(id -u)" -e HERMES_GID="$(id -g)" \
  -p 127.0.0.1:9119:9119 \
  -e HERMES_DASHBOARD=1 \
  -e HERMES_DASHBOARD_BASIC_AUTH_USERNAME=admin \
  -e HERMES_DASHBOARD_BASIC_AUTH_PASSWORD="$(openssl rand -hex 16)" \
  nousresearch/hermes-agent:latest gateway run
```

- Use the default entrypoint (`/init`); do not override it.
- Do not add `--user`; use `HERMES_UID`/`HERMES_GID`.
- Publish the dashboard to `127.0.0.1` and reach it through Tailscale SSH
  (`ssh -L 9119:127.0.0.1:9119 ...`) or Tailscale Serve. A non-loopback bind
  without an auth provider fails closed, and `HERMES_DASHBOARD_INSECURE` is a
  deprecated no-op. Tailnet-only reduces exposure, but it is still a shared
  trust domain; do not treat "only the tailnet can reach it" as authentication.
- Keep `/opt/data` the same path inside and out, so sibling sandbox mounts
  resolve on the host.
- If you also set `terminal.backend: docker`, mount
  `-v /var/run/docker.sock:/var/run/docker.sock` and accept the host-root
  trade-off. Test the sandbox mounts explicitly; #40368/#50798 may still bite.

## Claims that did not hold up

- **"The official Docker image is minimal / has no browser or search."**
  Outdated. The current image ships Chromium, Node, Git, OpenSSH, ripgrep,
  FFmpeg, and the Docker CLI ([Dockerfile docs][docker-docs]). Search is a
  tool/API integration, not a binary that must be baked in.
- **"`group_add: 999` fixes the Docker socket."** Not by itself with the s6
  image. The image's stage2 hook explains why `--group-add` alone is wiped by
  `initgroups()`, and the hook adds the `/etc/group` entry
  ([`stage2-hook.sh`][stage2]). You still need the socket mount.
- **"Docker makes the agent safe."** Only if the boundary is real. The Hermes
  docs say dangerous-command checks are **skipped** in the Docker backend
  because the container is the security boundary ([security docs][security]).
  A mounted socket, a broad host mount, or `--privileged` collapses that
  boundary.
- **"Rootless is fully supported."** Partial. Rootless Docker has an open
  egress-proxy bug and skips cgroup limits when controllers are unavailable;
  rootless Podman needs a manual
  `--userns=keep-id`. Test the exact path you plan to use.

## Sources

Official docs (accessed 2026-11-18):

- [Hermes Docker setup][docker-docs]
- [Configuration → Docker backend][config-docs]
- [Security → container isolation][security]
- [Installation → non-sudo / system service user installs][install]
- [Messaging → gateway commands][gateway-cmds]
- [Docker Engine security][docker-sec]
- [Docker rootless mode][docker-rootless]

Source (NousResearch/hermes-agent `main`):

- [`docker/stage2-hook.sh`][stage2] — socket GID handling, UID/GID remap,
  rejection of arbitrary `--user`.
- [`tools/environments/docker.py`][docker-py] — hardening flags, cgroup probe,
  runtime discovery, `docker_run_as_host_user`.
- [`tools/environments/docker_ownership.py`][docker-ownership] — rootless /
  userns handback skip.
- [`website/docs/user-guide/docker.md`][docker-md] and
  [`website/docs/user-guide/configuration.md`][config-md] — doc sources.

Issues and pull requests:

- [#142256][issue-142256] — Docker guide cannot satisfy the sandboxed backend
  it recommends (open).
- [#16703][issue-16703] — DooD socket permission failure (closed; fixed by
  #34407 in v2026.5.29).
- [#40368][issue-40368] — DooD sandbox bind mounts use in-container paths
  (open).
- [#50798][issue-50798] — docker-compose self-host sandbox mounts empty (open).
- [#84335][issue-84335] — DinD sidecar sandbox mounts empty (open).
- [#106909][issue-106909] and [#81281][issue-81281] — rootless Docker egress
  bind topology (open).
- [#4084][issue-4084] — Podman support for the container backend (closed).

Community reports:

- [What's your Hermes setup on a VPS or server?][reddit-vps] — Nous team and
  user replies.
- [Do you intentionally NOT install Hermes agent in a Docker container?][reddit-notdocker]
- [containerization is a huge hassle][reddit-hassle]
- [Do you contain your Agent?][reddit-contain]
- [I started running Hermes Agent inside Docker...][viky]
- [Run Hermes Agent locally with Ollama and rootless Podman][medium-podman]

[docker-docs]: https://hermes-agent.nousresearch.com/docs/user-guide/docker
[config-docs]: https://hermes-agent.nousresearch.com/docs/user-guide/configuration#docker-backend
[security]: https://hermes-agent.nousresearch.com/docs/user-guide/security
[install]: https://hermes-agent.nousresearch.com/docs/getting-started/installation#non-sudo--system-service-user-installs
[gateway-cmds]: https://hermes-agent.nousresearch.com/docs/user-guide/messaging/
[docker-sec]: https://docs.docker.com/engine/security/
[docker-rootless]: https://docs.docker.com/engine/security/rootless/
[docker-md]: https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/docker.md
[config-md]: https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/configuration.md
[stage2]: https://github.com/NousResearch/hermes-agent/blob/main/docker/stage2-hook.sh
[docker-py]: https://github.com/NousResearch/hermes-agent/blob/main/tools/environments/docker.py
[docker-ownership]: https://github.com/NousResearch/hermes-agent/blob/main/tools/environments/docker_ownership.py

[issue-142256]: https://github.com/NousResearch/hermes-agent/issues/142256
[issue-16703]: https://github.com/NousResearch/hermes-agent/issues/16703
[issue-40368]: https://github.com/NousResearch/hermes-agent/issues/40368
[issue-50798]: https://github.com/NousResearch/hermes-agent/issues/50798
[issue-84335]: https://github.com/NousResearch/hermes-agent/issues/84335
[issue-106909]: https://github.com/NousResearch/hermes-agent/issues/106909
[issue-81281]: https://github.com/NousResearch/hermes-agent/issues/81281
[issue-4084]: https://github.com/NousResearch/hermes-agent/issues/4084

[reddit-vps]: https://www.reddit.com/r/hermesagent/comments/1w8mbla/whats_your_hermes_setup_on_a_vps_or_server/
[reddit-notdocker]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/
[reddit-hassle]: https://www.reddit.com/r/hermesagent/comments/1tp5vej/containerization_is_a_huge_hassle/
[reddit-contain]: https://www.reddit.com/r/hermesagent/comments/1vpc202/do_you_contain_your_agent/
[viky]: https://www.reddit.com/r/hermesagent/comments/1wnds9i/i_started_running_hermes_agent_inside_docker/
[medium-podman]: https://medium.com/@y3t1_sec/run-hermes-agent-locally-and-securely-with-ollama-and-rootless-podman-on-arch-linux-bab1ff410bd9

[nous-team]: https://www.reddit.com/r/hermesagent/comments/1w8mbla/whats_your_hermes_setup_on_a_vps_or_server/p86onra/
[guidsen]: https://www.reddit.com/r/hermesagent/comments/1w8mbla/whats_your_hermes_setup_on_a_vps_or_server/p83upal/
[orthogonal]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/comment/oomgwlz/
[acrobatic]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/comment/p08ff31/
[joey]: https://www.reddit.com/r/hermesagent/comments/1vpc202/do_you_contain_your_agent/comment/p40tb4s/
[jumpy]: https://www.reddit.com/r/hermesagent/comments/1vpc202/do_you_contain_your_agent/comment/p3wrtof/
[electronic]: https://www.reddit.com/r/hermesagent/comments/1vpc202/do_you_contain_your_agent/comment/p3zu49w/
[digitalmahdi]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/comment/ootaqkl/
[transportation]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/comment/oomu0c6/
[viljaka]: https://www.reddit.com/r/hermesagent/comments/1tp5vej/containerization_is_a_huge_hassle/comment/oocb88h/
[mikespecter]: https://www.reddit.com/r/hermesagent/comments/1tp5vej/containerization_is_a_huge_hassle/comment/op3tbn3/
[manwel]: https://www.reddit.com/r/hermesagent/comments/1tr9l6p/do_you_intentionally_not_install_hermes_agent_in/comment/opexldd/
