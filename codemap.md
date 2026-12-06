# Repository Atlas: opentofu-infra

## Project Responsibility

Personal OpenTofu infra for a home homelab: a single standalone,
tailnet-only Hetzner Cloud VM that hosts the always-on `hermes` agent, plus
tailnet-wide configuration and Services the NixOS homelab host advertises,
plus the Cloudflare R2 buckets holding OpenTofu state and the hermes backup.
Three root modules (`terraform/hermes/`, `terraform/tailnet/`, `terraform/r2/`);
no Kubernetes, no cluster dependency. All validation runs locally through
pre-commit. The 3-node k3s cluster this repo previously built was
destroyed on 2026-11-28 and its configuration was removed.

## System Entry Points

- `terraform/hermes/hermes.tf` — the VM: firewall, existing SSH key lookup,
  and cloud-init tailnet enrolment.
- `terraform/hermes/onepassword.tf` — all secret sourcing (hcloud token,
  SSH key, Tailscale auth key) via the `onepassword` provider.
- `terraform/tailnet/services.tf` — the `svc:` objects, one `for_each` over a
  name→tag map, using the shared service tag.
- `terraform/tailnet/policy.hujson`, `policy.tf`, `dns.tf`, `settings.tf` —
  complete policy, DNS, and supported tailnet settings.
- `terraform/tailnet/onepassword.tf` — the tailnet API token (ephemeral).
- `terraform/r2/r2.tf` — the two R2 buckets and their lifecycle rule.
- `terraform/r2/onepassword.tf` — the Cloudflare API token (ephemeral).
- `terraform/hermes/terraform.tf`, `terraform/tailnet/terraform.tf` — partial
  `backend "s3"` blocks pointing at the R2 state bucket; endpoint and
  credentials come from `.env.tofu`.
- `terraform/hermes/terraform.tf` — version + provider pins
  (`~> 1.12` for OpenTofu; `hcloud ~> 1.62`, `onepassword 3.3.1`).
- `terraform/r2/terraform.tf` — bootstrap root pins (`cloudflare ~> 5.0`,
  `onepassword 3.3.1`), no backend.
- `pre-commit run --all-files` — the only validation surface
  (`fmt`, `validate`, `tflint`, `trivy`).
- `README.md` — setup, teardown, and operational notes.
- `docs/hermes-vm-bootstrap.md` — by-hand host preparation.
- `docs/hermes-observability.md` — by-hand hermes node_exporter/Alloy/OTLP
  setup.
- `docs/hermes-backup-r2.md` — restic backup of the hermes VM to the
  `hermes-backup` bucket, and the free-tier budget it fits in.
- `docs/homelab-ecosystem.md` — post-k3s ecosystem note and the
  `tag:hermes` Tailscale contract.
- `docs/agents/` — conventions for agent sessions (issue tracker,
  triage labels, domain docs).
- `AGENTS.md` — hard rules and quirks for OpenCode sessions.
- `skills-lock.json` — content-addressed vendored skills
  (`.agents/skills/`, `.claude/skills/`), restorable via
  `npx skills add`.

## Directory Map

| Directory | Responsibility Summary | Detailed Map |
|---|---|---|
| `terraform/hermes/` | The live root module: one standalone Hetzner VM for the hermes agent, tailnet-only access, cloud-init Tailscale enrolment. | [View Map](terraform/hermes/codemap.md) |
| `terraform/tailnet/` | Tailnet policy, DNS, settings, and Services (`svc:`) advertised by the NixOS homelab host. | [View Map](terraform/tailnet/codemap.md) |
| `terraform/r2/` | Bootstrap root: the Cloudflare R2 buckets for OpenTofu state and the hermes restic backup. | [View Map](terraform/r2/codemap.md) |
| `terraform/` | Namespace container; three live roots (`hermes/`, `tailnet/`, `r2/`). | [View Map](terraform/codemap.md) |
| `docs/` | Ecosystem note, hermes host notes, and agent-session conventions. | [View Map](docs/codemap.md) |
| `docs/agents/` | Conventions for AI/agent sessions: domain docs, issue tracker, triage labels. | [View Map](docs/agents/codemap.md) |

## Cross-Cutting Notes

- **Toolchain**: use `tofu`, not `terraform`. Pre-commit hooks are
  pinned via `--tf-path=tofu`. `tflint` and `trivy` are not installed
  by the toolchain; install them yourself.
- **Secrets**: sourced directly from 1Password via the `onepassword`
  provider, which authenticates through the local `op` CLI session —
  the machine running `tofu plan`/`apply` must have `op` installed
  and signed in. The applying host must also be on the Tailnet.
- **State**: in Cloudflare R2 (`tofu-state`), which encrypts at rest but keeps
  no previous versions; contains the Tailscale auth key via `user_data`. Keep
  `TF_ENCRYPTION` on through `.env.tofu`. The bootstrap root `terraform/r2/`
  keeps local state.
- **Hard rules** (full list in `AGENTS.md`): Tailscale is the only
  transport; the auth key must be reusable, non-ephemeral, and tagged
  `tag:hermes`; do not duplicate the Hetzner SSH key.
