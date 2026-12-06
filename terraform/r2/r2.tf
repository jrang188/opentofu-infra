# Two buckets, both held inside Cloudflare R2's free tier by design:
# 10 GB-month of Standard storage, 1M Class A and 10M Class B operations per
# month. Infrequent Access is excluded from the free tier, so `storage_class`
# is explicit rather than left to the provider default.
#
# R2 does not implement the S3 versioning APIs (PutBucketVersioning /
# GetBucketVersioning), so neither bucket can be versioned. A corrupted object
# has no automatic previous copy: the state bucket is protected by keeping the
# pre-migration local state files plus the restic backup described in
# docs/hermes-backup-r2.md, not by bucket versioning.

# --- OpenTofu remote state -------------------------------------------------

resource "cloudflare_r2_bucket" "state" {
  account_id    = var.cloudflare_account_id
  name          = var.state_bucket_name
  location      = var.bucket_location
  storage_class = "Standard"

  lifecycle {
    # `tofu destroy` here would take out the state of every other root in the
    # repo at once. R2 itself refuses to delete a non-empty bucket, so this is
    # the second of the two guards, not the only one.
    prevent_destroy = true
  }
}

# --- hermes backup --------------------------------------------------------

resource "cloudflare_r2_bucket" "backup" {
  account_id    = var.cloudflare_account_id
  name          = var.backup_bucket_name
  location      = var.bucket_location
  storage_class = "Standard"
}

# Failed multipart uploads leave billable parts behind until R2's own 7-day
# reap. restic's first upload is multipart and runs over a Tailscale link, so
# a dropped connection is likely rather than theoretical. Kept to a single
# rule per bucket on purpose: `cloudflare_r2_bucket_lifecycle` reorders a
# multi-rule list on read and flaps the plan
# (terraform-provider-cloudflare#7506).
resource "cloudflare_r2_bucket_lifecycle" "this" {
  for_each = toset([var.state_bucket_name, var.backup_bucket_name])

  account_id  = var.cloudflare_account_id
  bucket_name = each.value

  rules = [{
    id      = "abort-incomplete-multipart"
    enabled = true
    conditions = {
      prefix = ""
    }
    abort_multipart_uploads_transition = {
      condition = {
        type    = "Age"
        max_age = 86400
      }
    }
  }]
}
