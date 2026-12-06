terraform {
  required_version = "~> 1.12"

  # State lives in Cloudflare R2, created by ../r2. Deliberately partial: the
  # bucket name is the literal from terraform/r2/variables.tf, and the endpoint
  # plus S3 credentials come from the environment (AWS_ENDPOINT_URL_S3,
  # AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY) so no account ID or secret is
  # committed. Run init/plan/apply as:
  #   op run --env-file=../../.env.tofu -- tofu plan
  # `tofu init -backend=false`, which is what pre-commit's terraform_validate
  # hook runs, needs none of it.
  backend "s3" {
    bucket = "tofu-state"
    key    = "terraform/hermes/terraform.tfstate"
    region = "auto"

    # R2 is S3-compatible but not AWS: no credential/region/account validation,
    # no AWS checksum headers, and path-style addressing.
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true

    # Conditional PUTs (If-None-Match) are supported by R2, so the lockfile
    # works without DynamoDB. Recovery from a stuck lock: `tofu force-unlock
    # <id>`, then delete the `*.tflock` object. Known upstream caveat: a lock
    # write whose response is lost can 412 against itself on retry and stay
    # held (opentofu/opentofu#4405).
    use_lockfile = true
  }

  required_providers {
    hcloud = {
      source = "hetznercloud/hcloud"
      # Major pin: block silent 2.x bumps.
      version = "~> 1.62"
    }
    onepassword = {
      source  = "1password/onepassword"
      version = "3.3.1"
    }
    # No kubernetes provider: this root never talks to a cluster.
  }
}
