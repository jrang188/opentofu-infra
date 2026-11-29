# Tailscale Services (`svc:<name>`) consumed by the NixOS hosts in
# ../homelab-nix. A node can advertise a Service but cannot create it, so the
# objects live here; the host side is `homelab.tailscaleServices.<name>.port`
# in homelab-nix, which runs `tailscale serve --service=... --https=443`.
#
# Adding an app is two lines total:
#   1. one entry in `local.services` below, then `tofu apply`
#   2. `homelab.tailscaleServices.<name>.port = <port>;` in homelab-nix
#
# The ACL is written once and never touched again, because every service
# carries the same tag:
#
#   "tagOwners": { "tag:homelab-svc": ["autogroup:admin"] }
#   "grants": [
#     { "src": ["autogroup:member"], "dst": ["tag:homelab-svc"], "ip": ["*"] }
#   ]
#   "autoApprovers": {
#     "services": { "tag:homelab-svc": ["tag:homelab"] }
#   }
#
# The hosting node must carry `tag:homelab`; approval follows from the
# auto-approver, so no console click is needed after `tofu apply`.

locals {
  services = {
    grafana   = "Grafana dashboards"
    miniflux  = "RSS reader"
    paperless = "Document archive"
    pocket-id = "Passkey OIDC provider"
  }
}

resource "tailscale_service" "this" {
  for_each = local.services

  name    = "svc:${each.key}"
  comment = each.value

  # Always tcp:443: Tailscale terminates TLS for the service. The backend
  # port is a host-local detail (homelab.tailscaleServices.<name>.port), not
  # part of the service identity.
  ports = ["tcp:443"]

  # What the tag-based grant and auto-approver in the ACL match on.
  tags = [var.service_tag]
}
