output "state_bucket" {
  description = "Bucket name used by the `backend \"s3\"` block in terraform/hermes and terraform/tailnet."
  value       = cloudflare_r2_bucket.state.name
}

output "backup_bucket" {
  description = "Bucket name used as the restic repository target (s3:<s3_endpoint>/<backup_bucket>)."
  value       = cloudflare_r2_bucket.backup.name
}

output "s3_endpoint" {
  description = "S3 API endpoint for both buckets. Exported as AWS_ENDPOINT_URL_S3 in .env.tofu (gitignored). The account ID is not a secret, but it is deliberately absent from the committed backend blocks, which cannot interpolate."
  value       = "https://${var.cloudflare_account_id}.r2.cloudflarestorage.com"
}
