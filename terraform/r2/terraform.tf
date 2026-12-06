terraform {
  required_version = "~> 1.12"

  # No backend block on purpose — this is the bootstrap root. It creates the
  # R2 bucket the other two roots keep their state in, so it cannot keep its
  # own state there. Its state is local, small, and secret-free: the Cloudflare
  # API token is an ephemeral resource and never reaches state.
  required_providers {
    cloudflare = {
      source = "cloudflare/cloudflare"
      # Major pin: block silent 6.x bumps.
      version = "~> 5.0"
    }
    onepassword = {
      source  = "1password/onepassword"
      version = "3.3.1"
    }
  }
}
