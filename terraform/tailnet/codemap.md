# terraform/tailnet/

## Responsibility

Tailscale Services (`svc:<name>`) that the NixOS hosts in
`../homelab-nix` advertise. The objects are control-plane resources: a node
can advertise an endpoint but cannot create the Service itself.

## Design

- One `tailscale_service` resource with `for_each` over
  `local.services` (name → comment). Adding an app is one line here plus
  one line of Nix (`homelab.tailscaleServices.<name>.port`).
- Every service carries `var.service_tag` (`tag:homelab-svc`), which is what
  the ACL's tag-based `grants` entry and `autoApprovers.services` key match.
  That is why the policy never changes when an app is added.
- `ports` is always `tcp:443`: Tailscale terminates TLS. The backend port
  belongs to the host, not to the service identity.
- Provider auth is a tailnet API token from the 1Password item
  `tailscale-api-key`, consumed as an `ephemeral` resource so it never lands
  in state.

## Flow

1. `tofu init` (first run), then `tofu plan -out=tailnet.tfplan`.
2. `tofu apply tailnet.tfplan`.
3. On the host: `nixos-rebuild switch` (or restart
   `tailscale-serve-services.service`) to advertise the new endpoint, which
   the auto-approver then approves.

Removing a service from `local.services` deletes the Service object but does
**not** clear the host's local endpoint; run `tailscale serve clear
svc:<name>` on the host.

## Integration

- Host side: `homelab-nix/modules/tailscale-serve.nix`.
- ACL contract: `tagOwners` must contain the service tag; `grants` and
  `autoApprovers.services` must use it. Documented verbatim in `services.tf`.
- `miniflux` existed before this module and needs a one-time
  `tofu import 'tailscale_service.this["miniflux"]' svc:miniflux`.
