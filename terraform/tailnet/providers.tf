provider "onepassword" {
  account = "WAZ6QC3PINGPHPTDTK4UD6UGSI"
}

provider "tailscale" {
  # Ephemeral — never written to state. The API token belongs to the tailnet
  # this configuration manages, so `tailnet` is left at its default ("-").
  api_key = ephemeral.onepassword_item.tailscale_api_key.credential
}
