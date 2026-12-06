# Secrets via 1Password; the provider authenticates through the local `op`
# CLI session. Ephemeral only where the consuming argument accepts it.

locals {
  onepassword_vault = "Development"
}

# --- cloudflare provider auth (ephemeral — never touches state) -------------

ephemeral "onepassword_item" "cloudflare_api_token" {
  vault = local.onepassword_vault
  title = "cloudflare-r2-api-token"

  # An account-owned Cloudflare API token scoped with the single permission
  # group `Workers R2 Storage Write`, stored in the item's `credential` field.
  # Create it under Cloudflare dashboard > R2 > Manage API tokens; that page is
  # the only place the token value is displayed. This is *not* the R2 S3
  # credential pair used by the state backend — see README "State backend".
}
