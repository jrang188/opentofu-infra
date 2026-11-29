# terraform/

## Responsibility

Namespace container for OpenTofu root modules. Holds two live roots: the
standalone hermes-agent VM (`hermes/`) and the Tailscale Services
consumed by the NixOS homelab host (`tailnet/`).

## Design

Each immediate subdir that contains a `*.tf` is a separate OpenTofu
root with its own state, init, plan, and apply cycle. Do not run
`tofu` commands from this folder — `tofu init` and friends must run
inside the subdir that owns the root module.

| Directory | Root module | Providers | State |
|---|---|---|---|
| `hermes/` | one tailnet-only VM for the hermes agent | `hcloud`, `onepassword` | local, `hermes/terraform.tfstate` |
| `tailnet/` | Tailscale Services (`svc:`) advertised by the NixOS homelab host | `tailscale`, `onepassword` | local, `tailnet/terraform.tfstate` |

## Flow

Not applicable — passthrough. See `terraform/hermes/codemap.md` for the
apply flow.

## Integration

Contains `terraform/hermes/` and `terraform/tailnet/` (see their maps).
Pre-commit's `terraform_fmt` runs from the repo root and is recursive, so it
covers this folder automatically.
