# terraform/tailnet/

## Responsibility

Tailnet-wide policy, DNS, settings, and Tailscale Services (`svc:<name>`)
that the NixOS hosts in `../homelab-nix` advertise. The policy, DNS
configuration, settings, and all eight Services use the GCS state prefix
`opentofu-infra/tailnet`.

## Design

- `policy.hujson` is the complete access policy, and `policy.tf`
  (`tailscale_acl.tailnet`) owns all of it: `grants`, `ssh`, `tagOwners`,
  `nodeAttrs`, and `autoApprovers`. The broad
  `src: ["*"] → dst: ["*"]` grant is preserved intentionally; changing
  access is a separate policy decision.
- The `ssh` rules are owned by intent, not by host: members may SSH to their
  own devices and to `tag:homelab`/`tag:hermes`, and `tag:hermes` may SSH to
  `tag:homelab` as `root` only. That last rule exists because the hermes VM
  is tagged, so the member rules never match it; it is `accept` because
  tagged sources cannot use `check`, and the user is explicit because
  `autogroup:nonroot` would admit every non-root account on the host. The
  trade-off is that the hermes VM becomes the trust boundary for the homelab
  host (Paperless data, Grafana credentials) — revisit if `tag:homelab` gains
  a second member.
- `dns.tf` (`tailscale_dns_configuration.tailnet`) owns the entire DNS
  configuration: MagicDNS on, no local-DNS override, no search paths. Do not
  combine it with the provider's individual DNS resources.
- `settings.tf` (`tailscale_tailnet_settings.tailnet`) preserves the current
  tailnet-wide settings, including HTTPS enabled, device auto-updates on,
  180-day key duration, passive route failover, and the existing approval
  and logging choices.
- `services.tf` has one `tailscale_service.this` resource with `for_each`
  over `local.services` (name → tag). All eight Services — `alloy`,
  `glance`, `grafana`, `karakeep`, `loki`, `miniflux`, `paperless`, and
  `pocket-id` — carry `var.service_tag` (`tag:homelab-svc`), which is what the
  policy's tag-based `grants` entry and `autoApprovers.services` key match.
  Adding an app is one entry here plus one line of Nix
  (`homelab.tailscaleServices.<name>.port`). `alloy` (OTLP HTTP 4318) and
  `loki` (HTTP 3100) are ingest backends for the hermes VM, not user-facing
  apps; the rest are apps the homelab host advertises.
- `ports` is always `tcp:443`: Tailscale terminates TLS. The backend port
  belongs to the host, not to the service identity.
- `terraform.tf` pins OpenTofu `~> 1.12` and `tailscale/tailscale ~> 0.30`,
  and `onepassword 3.3.1`; its `gcs` backend points at
  `opentofu-infra/tailnet` in `homelab-517600-tofu-state`. `providers.tf`
  leaves the Tailscale provider's `tailnet` at its default (`-`).
- `encryption.tf` — AES-GCM state and plan encryption (plans enforced) keyed
  by `var.state_encryption_passphrase`, an ephemeral variable the dev shell
  fills from 1Password. The passphrase never enters state.
- Provider auth is a tailnet API token from the 1Password item
  `tailscale-api-key` (`credential` field, `Development` vault), consumed
  as an `ephemeral` resource so it never lands in state. Treat it as
  admin-grade: it can read and rewrite the policy.
- `variables.tf` defines `service_tag` (regex-validated `tag:*`, default
  `tag:homelab-svc`, non-null). `outputs.tf` exposes the managed Services
  keyed by short name with name, VIPs, and ports.

## Flow

1. `tofu init` (first run), then `tofu plan -out=tailnet.tfplan`.
2. `tofu show tailnet.tfplan` and review the complete plan — the policy
   resource owns tags and SSH too.
3. `tofu apply tailnet.tfplan`.
4. On the host: `nixos-rebuild switch` (or restart
   `tailscale-serve-services.service`) to advertise the new endpoint, which
   the auto-approver then approves.

Removing a service from `local.services` deletes the Service object but does
**not** clear the host's local endpoint; run `tailscale serve clear
svc:<name>` on the host and drop its `homelab.tailscaleServices` entry.

## Integration

- Host side: `homelab-nix/modules/tailscale-serve.nix`, which turns
  `homelab.tailscaleServices.<name>.port` into
  `tailscale serve --service=svc:<name> --https=443
  http://127.0.0.1:<port>` for every entry in one sequential unit.
- ACL contract: `tagOwners` must contain `tag:homelab-svc`; `grants` and
  `autoApprovers.services` must use it. `autoApprovers.services` maps the
  service tag to `tag:homelab`, so the hosting node must carry
  `tag:homelab`. Documented verbatim in `services.tf` and `policy.hujson`.
- The policy also owns `tag:hermes` / `tag:homelab` ownership and the SSH
  rules for both, so policy changes affect the whole tailnet, including the
  hermes VM in `../hermes`.
- The original four Services existed before adoption; `glance`, `karakeep`,
  `alloy`, and `loki` were added later. All eight are tracked in state.
