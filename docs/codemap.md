# Directory Atlas: docs/

## Responsibility

The repo's non-code documentation. Setup/teardown truth lives in
`README.md` and the agent hard rules in `AGENTS.md` — this folder holds the
hermes host notes, the post-k3s ecosystem note, and agent-session conventions.

## Design

Five sub-areas:

- `homelab-ecosystem.md` — the only top-level ecosystem file: the
  decommissioned k3s cluster in one paragraph, then the `tag:hermes` Tailscale
  contract and secrets flow that still apply.
- `hermes-agent-docker-vps.md` — research note comparing the Hermes Docker
  terminal backend with a full-container deployment, and
  `hermes-vm-bootstrap.md` — the by-hand host preparation performed on the
  `hermes` VM (non-sudo service account, rootless Docker). Neither is in
  Terraform state.
- `hermes-data-volume.md` — the ext4 data volume for `/home/hermes/.hermes`:
  fstab/systemd mount, the one-time migration off the root disk, online
  growth, and the delete-protection teardown. The volume resource is in
  Terraform; the host-side setup is not.
- `hermes-observability.md` — the by-hand `node_exporter` / Alloy / OTLP
  setup that feeds the hermes VM's host metrics, journal, and gateway health
  into the liberty-prime stack over Tailscale. Also not in Terraform state.
- `agents/` — conventions for AI/agent sessions: how to consume domain docs
  (`domain.md`), how to use the GitHub issue tracker (`issue-tracker.md`), and
  the triage label vocabulary (`triage-labels.md`).

## Flow

- `homelab-ecosystem.md` is read first for the repo's current scope and the
  Tailnet tag convention.
- `agents/` docs are read by agent sessions before/during work: `domain.md`
  first (what to read before exploring), then the tracker and label docs when
  an issue needs creating, labelling, or resolving.

## Integration

- Root `codemap.md` lists `docs/homelab-ecosystem.md` as a system entry point.
- `README.md` links `docs/hermes-vm-bootstrap.md` and
  `docs/hermes-data-volume.md` from the hermes section.
- `AGENTS.md` (Agent skills section) points at `docs/agents/issue-tracker.md`,
  `docs/agents/triage-labels.md`, and `docs/agents/domain.md`.
