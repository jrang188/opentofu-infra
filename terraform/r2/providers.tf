provider "onepassword" {
  account = "WAZ6QC3PINGPHPTDTK4UD6UGSI"
}

provider "cloudflare" {
  # Ephemeral — never written to state. An account-owned API token holding the
  # `Workers R2 Storage Write` permission group; nothing else on the account is
  # reachable with it.
  api_token = ephemeral.onepassword_item.cloudflare_api_token.credential
}
