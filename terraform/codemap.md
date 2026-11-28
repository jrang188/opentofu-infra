# terraform/

## Responsibility

Namespace container for OpenTofu root modules. Holds one live root: the
standalone hermes-agent VM (`hermes/`).

## Design

Each immediate subdir that contains a `*.tf` is a separate OpenTofu
root with its own state, init, plan, and apply cycle. Do not run
`tofu` commands from this folder — `tofu init` and friends must run
inside the subdir that owns the root module.

| Directory | Root module | Providers | State |
|---|---|---|---|
| `hermes/` | one tailnet-only VM for the hermes agent | `hcloud`, `onepassword` | local, `hermes/terraform.tfstate` |

## Flow

Not applicable — passthrough. See `terraform/hermes/codemap.md` for the
apply flow.

## Integration

Contains only `terraform/hermes/` (see its map). Pre-commit's
`terraform_fmt` runs from the repo root and is recursive, so it covers
this folder automatically.
