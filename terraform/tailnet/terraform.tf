terraform {
  required_version = "~> 1.12"

  backend "gcs" {
    bucket = "homelab-517600-tofu-state"
    prefix = "opentofu-infra/tailnet"
  }

  required_providers {
    tailscale = {
      source = "tailscale/tailscale"
      # Major pin: block a silent 1.x bump.
      version = "~> 0.30"
    }
    onepassword = {
      source  = "1password/onepassword"
      version = "3.3.1"
    }
  }
}
