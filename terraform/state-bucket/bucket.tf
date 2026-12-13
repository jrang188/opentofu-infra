# Adopt the existing Google-managed encryption and no separate access-log bucket.
#trivy:ignore:AVD-GCP-0066 trivy:ignore:AVD-GCP-0077
resource "google_storage_bucket" "state" {
  name                        = "homelab-517600-tofu-state"
  project                     = "homelab-517600"
  location                    = "US-WEST1"
  storage_class               = "STANDARD"
  force_destroy               = false
  public_access_prevention    = "enforced"
  uniform_bucket_level_access = true

  versioning {
    enabled = true
  }

  soft_delete_policy {
    retention_duration_seconds = 604800
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Adopt the existing project owner's bucket-only administrator grant.
#trivy:ignore:AVD-GCP-0003 trivy:ignore:AVD-GCP-0069
resource "google_storage_bucket_iam_member" "owner_storage_admin" {
  bucket = google_storage_bucket.state.name
  role   = "roles/storage.admin"
  member = "user:${var.state_bucket_admin_email}"
}

import {
  to = google_storage_bucket.state
  id = "homelab-517600/homelab-517600-tofu-state"
}

import {
  to = google_storage_bucket_iam_member.owner_storage_admin
  id = "b/homelab-517600-tofu-state roles/storage.admin user:${var.state_bucket_admin_email}"
}
