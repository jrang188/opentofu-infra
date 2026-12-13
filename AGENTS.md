# AGENTS.md

Repo: personal OpenTofu infra. The workload roots are `terraform/hermes/` (a
single standalone, tailnet-only Hetzner Cloud VM hosting the `hermes` agent)
and `terraform/tailnet/` (tailnet policy, DNS, settings, and Services that the
NixOS homelab host advertises). `terraform/state-bucket/` manages their GCS
bucket independently. The README is the source of truth for setup, teardown,
state migration, and operational caveats — do not duplicate it here.

The 3-node Hetzner k3s cluster this repo used to provision was destroyed on
2026-11-28. Its module, Packer templates, runbooks, and kube-hetzner skills
were removed; they remain in git history.

## Tooling

- Use `tofu`, not `terraform`. pre-commit hooks are pinned to `tofu` via
  `--tf-path=tofu`; the toolchain installs neither `tflint` nor `trivy` (see
  README "Development").
- OpenTofu `~> 1.12`. Provider `hcloud` is major-pinned `~> 1.62` to block a
  silent 2.x bump, and `onepassword` is pinned exactly to `3.3.1` — keep both
  pins, commit `.terraform.lock.hcl`.
- No test framework, no language runtime — all verification is via
  `pre-commit run --all-files` and the `tofu plan/apply` flow described in the
  README.

## Hard rules

- **Tailscale is the only transport.** The hcloud firewall has zero rules, so
  there is no public inbound on any port. The machine running `tofu
  plan`/`apply` or SSHing to the VM must be logged in to the same Tailnet.
- **The Tailscale auth key must be reusable, non-ephemeral, and tagged
  `tag:hermes`.** Ephemeral keys reap the VM when it goes offline, and tags are
  fixed at key creation — do not reuse a key created for a different tag.
  `tag:hermes` must be listed in the Tailnet ACL `tagOwners`.
- **Do not create a second Hetzner SSH key.** Hetzner rejects duplicate keys
  per project; `terraform/hermes` looks up the existing key by fingerprint.
  If the key is absent from the project (the live server's original key was
  deleted with the k3s teardown), re-register the same public key rather than
  creating a different one, and update `hermes_ssh_key_fingerprint` if it
  rotates.
- **Secrets come from 1Password** via the `onepassword` provider, which
  authenticates through the local `op` CLI session.
- **Tailscale Services carry `tag:homelab-svc`.** That tag is the key of the
  ACL's tag-based `grants` entry and `autoApprovers.services` rule; a service
  without it does not match these rules. The hosting node must
  carry `tag:homelab`. Do not add per-service grants — they defeat the point
  of the tag-based policy in `terraform/tailnet`.

## Secrets and state

- `hermes` and `tailnet` encrypt their GCS state and saved plans with a
  passphrase loaded from 1Password by `nix-shell`; `state-bucket` uses local
  state. The 1Password data source stores the Tailscale auth key in Hermes
  state. Read README "OpenTofu state" before running either workload root,
  migrating state, or changing encryption.
- Workload provider secrets are read from 1Password. Do not copy secrets into
  `terraform.tfvars` or commit them.

## Vendored skills (`.agents/skills/`, `.claude/skills/`)

These directories are gitignored and restored from `skills-lock.json`
(`npx skills add ...`). They are not project code. For Terraform / OpenTofu
work in this repo, load `terraform-skill` first (diagnose-first guidance with
risk-category routing), and `terraform-style-guide` / `terraform-test` /
`refactor-module` as needed. Don't edit files under `.agents/skills/` or
`.claude/skills/` directly — they are content-addressed by the lockfile.

## Pre-commit quirks

- First-run `terraform_validate` downloads providers via `tofu init -backend=false`;
  it needs connectivity but no backend credentials. Later runs reuse the
  cached `.terraform/`.
- `terraform_trivy` is invoked with `--skip-dirs=**/.terraform` so it does not
  scan provider binaries and downloaded modules. Do not drop that flag.
- `terraform_fmt` runs from the repo root and is recursive.

## Repository Map

A full codemap is available at `codemap.md` in the project root.

Before working on any task, read `codemap.md` to understand:

- Project architecture and entry points
- Directory responsibilities and design patterns
- Data flow and integration points between modules

For deep work on a specific folder, also read that folder's `codemap.md`.

## When a task is unclear

If a request would change the VM's network exposure (firewall rules, public IP
use, transport) or its Tailnet identity (tag, auth key), stop and read the
relevant section of `README.md` before proposing a diff.

## Agent skills

### Issue tracker

Issues are tracked as GitHub issues (via the `gh` CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `CONTEXT.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.
