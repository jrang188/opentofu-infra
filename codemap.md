# Repository Atlas: opentofu-infra

## Project Responsibility

Personal OpenTofu infra for a home homelab: a single standalone,
tailnet-only Hetzner Cloud VM that hosts the always-on `hermes` agent, plus
tailnet-wide configuration and Services the NixOS homelab host advertises.
The `terraform/hermes/` and `terraform/tailnet/` roots use separate prefixes in
GCS; `terraform/state-bucket/` manages the bucket with local state. No
Kubernetes or cluster dependency. All validation runs locally through
pre-commit. The 3-node k3s cluster this repo previously built was
destroyed on 2026-11-28 and its configuration was removed.

## System Entry Points

- `terraform/hermes/hermes.tf` — the VM: firewall, existing SSH key lookup,
  and cloud-init tailnet enrolment.
- `terraform/hermes/volume.tf` — the delete-protected ext4 data volume for
  `/home/hermes/.hermes`; mounting and migration are manual.
- `terraform/hermes/onepassword.tf` — secret sourcing (hcloud token,
  Tailscale auth key) via the `onepassword` provider; the Hetzner SSH key is
  looked up in `hermes.tf` by fingerprint, not sourced here.
- `terraform/tailnet/services.tf` — the `svc:` objects, one `for_each` over a
  name→tag map, using the shared service tag.
- `terraform/tailnet/policy.hujson`, `policy.tf`, `dns.tf`, `settings.tf` —
  complete policy, DNS, and supported tailnet settings.
- `terraform/tailnet/onepassword.tf` — the tailnet API token (ephemeral).
- `terraform/hermes/terraform.tf` — version + GCS backend + provider pins
  (`~> 1.12` for OpenTofu; `hcloud ~> 1.62`, `onepassword 3.3.1`).
- `terraform/hermes/encryption.tf`, `terraform/tailnet/encryption.tf` —
  AES-GCM state and plan encryption keyed by an ephemeral passphrase
  variable.
- `terraform/state-bucket/` — manage the GCS bucket and its administrator
  grant.
- `.envrc` + `shell.nix` — load the OpenTofu encryption passphrase from
  1Password when entering the dev shell (direnv or `nix-shell`).
- `pre-commit run --all-files` — the only validation surface
  (`fmt`, `validate`, `tflint`, `trivy`).
- `README.md` — setup, teardown, and operational notes.
- `docs/hermes-vm-bootstrap.md` — by-hand host preparation.
- `docs/hermes-data-volume.md` — data-volume mount, migration, growth, and
  teardown.
- `docs/hermes-observability.md` — by-hand hermes node_exporter/Alloy/OTLP
  setup.
- `docs/homelab-ecosystem.md` — post-k3s ecosystem note and the
  `tag:hermes` Tailscale contract.
- `docs/hermes-agent-docker-vps.md` — research note on Docker vs. systemd
  deployment for the agent.
- `docs/handoffs/` — dated session handoffs (hermes VM, observability);
  historical snapshots, not current setup truth.
- `docs/agents/` — conventions for agent sessions (issue tracker,
  triage labels, domain docs).
- `AGENTS.md` — hard rules and quirks for OpenCode sessions.
- `skills-lock.json` — content-addressed vendored skills
  (`.agents/skills/`, `.claude/skills/`), restorable via
  `npx skills add`.

## Directory Map

| Directory | Responsibility Summary | Detailed Map |
|---|---|---|
| `terraform/hermes/` | The live root module: one standalone Hetzner VM for the hermes agent, tailnet-only access, cloud-init Tailscale enrolment, and a delete-protected data volume for the agent's state. | [View Map](terraform/hermes/codemap.md) |
| `terraform/tailnet/` | Tailnet policy, DNS, settings, and Services (`svc:`) advertised by the NixOS homelab host. | [View Map](terraform/tailnet/codemap.md) |
| `terraform/` | Namespace container for the `hermes/`, `tailnet/`, and `state-bucket/` roots. | [View Map](terraform/codemap.md) |
| `docs/` | Ecosystem note, hermes host notes, dated handoffs, and agent-session conventions. | [View Map](docs/codemap.md) |
| `docs/agents/` | Conventions for AI/agent sessions: domain docs, issue tracker, triage labels. | [View Map](docs/agents/codemap.md) |

## Cross-Cutting Notes

- **Toolchain**: use `tofu`, not `terraform`. Pre-commit hooks are
  pinned via `--tf-path=tofu`. `tflint` and `trivy` are not installed
  by the toolchain; install them yourself.
- **Secrets**: sourced directly from 1Password via the `onepassword`
  provider, which authenticates through the local `op` CLI session —
  the machine running `tofu plan`/`apply` must have `op` installed
  and signed in. The applying host must also be on the Tailnet.
- **State**: the Hermes state contains the Tailscale auth key in its 1Password
  data source record.
  See README "OpenTofu state" for migration, encryption, and bucket adoption.
- **Hard rules** (full list in `AGENTS.md`): Tailscale is the only
  transport; the auth key must be reusable, non-ephemeral, and tagged
  `tag:hermes`; do not duplicate the Hetzner SSH key.
