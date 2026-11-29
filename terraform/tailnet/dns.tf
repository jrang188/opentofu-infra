# This resource owns the entire DNS configuration; do not combine it with the
# provider's individual DNS resources.
resource "tailscale_dns_configuration" "tailnet" {
  magic_dns          = true
  override_local_dns = false
  search_paths       = []
}
