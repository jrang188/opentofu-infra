terraform {
  required_version = "~> 1.12"

  # State lives in Cloudflare R2, created by ../r2 — same partial configuration
  # as terraform/hermes (backends cannot reference variables or locals, hence
  # the duplicated literal). Run init/plan/apply as:
  #   op run --env-file=../../.env.tofu -- tofu plan
  backend "s3" {
    bucket = "tofu-state"
    key    = "terraform/tailnet/terraform.tfstate"
    region = "auto"

    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
    use_lockfile                = true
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
