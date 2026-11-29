# This resource owns the entire policy, not just the access grants.
resource "tailscale_acl" "tailnet" {
  acl = file("${path.module}/policy.hujson")
}
