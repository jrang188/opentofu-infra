# terraform/

## Responsibility

Namespace container for OpenTofu root modules. Holds three live roots: the
standalone hermes-agent VM (`hermes/`), the tailnet-wide policy, DNS,
settings, and Tailscale Services (`tailnet/`) consumed by the NixOS homelab
host, and the Cloudflare R2 buckets for state and backup (`r2/`).

## Design

Each immediate subdir that contains a `*.tf` is a separate OpenTofu
root with its own state, init, plan, and apply cycle. Do not run
`tofu` commands from this folder — `tofu init` and friends must run
inside the subdir that owns the root module. There are no shared modules
or cross-root data sources.

| Directory | Root module | Providers | State |
|---|---|---|---|
| `hermes/` | one tailnet-only VM for the hermes agent | `hcloud`, `onepassword` | R2, `tofu-state` @ `terraform/hermes/terraform.tfstate` |
| `tailnet/` | complete tailnet policy, DNS config, tailnet settings, and the `svc:` Services advertised by the NixOS homelab host | `tailscale`, `onepassword` | R2, `tofu-state` @ `terraform/tailnet/terraform.tfstate` |
| `r2/` | the two Cloudflare R2 buckets: OpenTofu state and the hermes backup | `cloudflare`, `onepassword` | local, `r2/terraform.tfstate` (bootstrap root — it creates the bucket the others use) |

All three commit their own `.terraform.lock.hcl`. Version pins are OpenTofu
`~> 1.12` plus `hcloud ~> 1.62`, `tailscale ~> 0.30`, `cloudflare ~> 5.0`, and
`onepassword 3.3.1` as applicable. `*.tfstate` and `*.tfplan` files are
gitignored. Apply order is `r2/` first: nothing else can reach its state
bucket before it exists.

## Flow

Not applicable — passthrough. Run `tofu init` / `plan` / `apply` inside
each root; see `terraform/hermes/codemap.md`,
`terraform/tailnet/codemap.md`, and `terraform/r2/codemap.md` for the
specific flows. The two roots with remote state are always driven through
`op run --env-file=../../.env.tofu --` so the S3 backend gets its credentials.

## Integration

Contains `terraform/hermes/`, `terraform/tailnet/`, and `terraform/r2/` (see
their maps). Pre-commit's `terraform_fmt` runs from the repo root and is
recursive, so it covers this folder automatically; the repo-root `.tflint.hcl`
is what `terraform_tflint` uses.
