# Tailscale Services (`svc:<name>`) consumed by the NixOS hosts in
# ../homelab-nix. A node can advertise a Service but cannot create it, so the
# objects live here; the host side is `homelab.tailscaleServices.<name>.port`
# in homelab-nix, which runs `tailscale serve --service=... --https=443`.
#
# Adding an app is two lines total:
#   1. one entry in `local.services` below, then `tofu apply`
#   2. `homelab.tailscaleServices.<name>.port = <port>;` in homelab-nix
#
# New services use the shared service tag:
#
#   "tagOwners": { "tag:homelab-svc": ["autogroup:admin"] }
#   "grants": [
#     { "src": ["autogroup:member"], "dst": ["tag:homelab-svc"], "ip": ["*"] }
#   ]
#   "autoApprovers": {
#     "services": { "tag:homelab-svc": ["tag:homelab"] }
#   }
#
# The hosting node must carry `tag:homelab` for automatic approval.

locals {
  services = {
    alloy     = var.service_tag
    glance    = var.service_tag
    grafana   = var.service_tag
    karakeep  = var.service_tag
    loki      = var.service_tag
    miniflux  = var.service_tag
    paperless = var.service_tag
    pocket-id = var.service_tag
  }
}

resource "tailscale_service" "this" {
  for_each = local.services

  name = "svc:${each.key}"

  # Always tcp:443: Tailscale terminates TLS for the service. The backend
  # port is a host-local detail (homelab.tailscaleServices.<name>.port), not
  # part of the service identity.
  ports = ["tcp:443"]

  tags = [each.value]
}
