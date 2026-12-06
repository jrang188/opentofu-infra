variable "cloudflare_account_id" {
  description = "Cloudflare account ID that owns the R2 buckets. Found in the dashboard under R2 > Account details; also the subdomain of the S3 endpoint."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.cloudflare_account_id))
    error_message = "cloudflare_account_id must be the 32-character lowercase hex account ID, with no dashes."
  }

  nullable = false
}

variable "state_bucket_name" {
  description = "Bucket holding the OpenTofu state of every other root in this repo. Must match the literal `bucket` in their backend blocks."
  type        = string
  default     = "tofu-state"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9\\-]{1,61}[a-z0-9]$", var.state_bucket_name))
    error_message = "state_bucket_name must be 3-63 characters of lowercase letters, digits, and interior dashes."
  }

  nullable = false
}

variable "backup_bucket_name" {
  description = "Bucket for the hermes restic backup repository."
  type        = string
  default     = "hermes-backup"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9\\-]{1,61}[a-z0-9]$", var.backup_bucket_name))
    error_message = "backup_bucket_name must be 3-63 characters of lowercase letters, digits, and interior dashes."
  }

  nullable = false
}

variable "bucket_location" {
  description = "R2 location hint. Only honoured when a bucket is first created, and immutable afterwards; changing it on a live bucket plans a recreate that prevent_destroy blocks. Default weur: the hermes VM writes from Hetzner fsn1."
  type        = string
  default     = "weur"

  validation {
    condition     = contains(["apac", "eeur", "enam", "weur", "wnam", "oc"], var.bucket_location)
    error_message = "bucket_location must be one of apac, eeur, enam, weur, wnam, oc."
  }

  nullable = false
}
