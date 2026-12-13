# terraform/

## Responsibility

Namespace container for OpenTofu root modules. Holds the standalone
hermes-agent VM (`hermes/`), the tailnet-wide policy, DNS, settings, and
Tailscale Services (`tailnet/`), and their shared state bucket (`state-bucket/`).

## Design

Each immediate subdir that contains a `*.tf` is a separate OpenTofu
root with its own state, init, plan, and apply cycle. Do not run
`tofu` commands from this folder — `tofu init` and friends must run
inside the subdir that owns the root module. There are no shared modules
or cross-root data sources.

| Directory | Root module | Providers | State |
|---|---|---|---|
| `hermes/` | one tailnet-only VM for the hermes agent | `hcloud`, `onepassword` | GCS, `opentofu-infra/hermes` |
| `tailnet/` | complete tailnet policy, DNS config, tailnet settings, and the `svc:` Services advertised by the NixOS homelab host | `tailscale`, `onepassword` | GCS, `opentofu-infra/tailnet` |
| `state-bucket/` | state bucket and its administrator grant | `google` | local |

Each root commits its own `.terraform.lock.hcl`. Version pins are OpenTofu
`~> 1.12` plus `hcloud ~> 1.62`, `tailscale ~> 0.30`, and `onepassword 3.3.1`
as applicable. `terraform.tfstate` and `*.tfplan` files are gitignored but
present locally.

## Flow

Run `tofu init` / `plan` / `apply` inside each root. See README
"OpenTofu state" for migration and bucket adoption.

## Integration

Contains `terraform/hermes/` and `terraform/tailnet/` (see their maps).
Pre-commit's `terraform_fmt` runs from the repo root and is recursive, so it
covers this folder automatically; the repo-root `.tflint.hcl` is what
`terraform_tflint` uses.
