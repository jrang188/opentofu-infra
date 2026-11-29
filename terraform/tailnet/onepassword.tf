# Secrets via 1Password; the provider authenticates through the local `op`
# CLI session. Ephemeral only where the consuming argument accepts it.

locals {
  onepassword_vault = "Development"
}

# --- tailscale provider auth (ephemeral — never touches state) -------------

ephemeral "onepassword_item" "tailscale_api_key" {
  vault = local.onepassword_vault
  title = "tailscale-api-key"

  # A tailnet API access token (Tailscale admin console > Settings > Keys >
  # API access token), stored in the item's `credential` field. Tailnet-wide,
  # so treat it as admin-grade: it can read and rewrite the policy file.
}
