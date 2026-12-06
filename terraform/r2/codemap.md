# terraform/r2/

## Responsibility

The bootstrap root: two Cloudflare R2 buckets, both inside the free tier.

- `cloudflare_r2_bucket.state` — `tofu-state`, the `backend "s3"` target for
  `terraform/hermes` and `terraform/tailnet`.
- `cloudflare_r2_bucket.backup` — `hermes-backup`, the restic repository for the
  hermes VM (`docs/hermes-backup-r2.md`).

It owns bucket existence, location, storage class, and one lifecycle rule per
bucket. It does **not** own credentials: Cloudflare shows an R2 S3 secret once,
in the dashboard, so the two access-key pairs are created by hand and live in
1Password.

## Design

- `terraform.tf` — no `backend` block, deliberately. This root creates the
  bucket the other roots store state in, so it has nowhere to put its own state
  except locally (`terraform.tfstate`, gitignored). Provider pins: `cloudflare
  ~> 5.0` (major pin), `onepassword 3.3.1` (exact). Own lockfile.
- `providers.tf` — `cloudflare.api_token` from
  `ephemeral.onepassword_item.cloudflare_api_token.credential`, so the token is
  fetched per run and never written to state. `onepassword` pinned to the
  account UUID and authenticating through the local `op` CLI session.
- `onepassword.tf` — the single ephemeral item, `cloudflare-r2-api-token`
  (account-owned API token, permission group `Workers R2 Storage Write`).
- `r2.tf` — the resources. `storage_class = "Standard"` is explicit because the
  free tier covers Standard only, not Infrequent Access. `location` is a
  creation-time hint (default `weur`, nearest to the Hetzner `fsn1` writer) and
  later changes plan a replace, which `prevent_destroy` on the state bucket
  blocks. `cloudflare_r2_bucket_lifecycle` aborts incomplete multipart uploads
  after a day; it is a `for_each` over the two bucket names with exactly one
  rule each, because a multi-rule list is reordered on read and flaps the plan
  (terraform-provider-cloudflare#7506).
- `variables.tf` — `cloudflare_account_id` (32-hex regex, no default, it is the
  one value that must be right), `state_bucket_name` / `backup_bucket_name`
  (bucket-name regex, defaults `tofu-state` / `hermes-backup`), `bucket_location`
  (enum of the six R2 hints). All `nullable = false`.
- `outputs.tf` — `state_bucket`, `backup_bucket`, and `s3_endpoint`
  (`https://<account>.r2.cloudflarestorage.com`). `s3_endpoint` is what goes
  into `.env.tofu` as `AWS_ENDPOINT_URL_S3`; keeping it out of the committed
  backend blocks (which cannot interpolate) is why it travels as an env var.
- `terraform.tfvars.example` — copy to `terraform.tfvars`. Account ID and names
  only; the token comes from 1Password. Committable, like
  `terraform/hermes/terraform.tfvars` — none of it is a secret.

What R2 does not do, and therefore what this root cannot express: no bucket
versioning (`PutBucketVersioning` is unimplemented), no bucket policies, no
ACLs, no server-side encryption configuration (objects are encrypted at rest
always). A deleted or overwritten state object has no previous version, so
recovery depends on the local pre-migration copy and the restic backup.

## Flow

1. Prerequisites, once: R2 enabled on the Cloudflare account; the 1Password
   items `cloudflare-r2-api-token`, `r2-tofu-state`, `r2-hermes-backup`
   (see README `terraform/r2`).
2. `cp terraform.tfvars.example terraform.tfvars`, fill in
   `cloudflare_account_id`.
3. `tofu init` — this root needs no backend credentials, only `op`.
4. `tofu plan -out=r2.tfplan` → review → `tofu apply r2.tfplan`.
5. `tofu output s3_endpoint` → paste into `.env.tofu` as
   `AWS_ENDPOINT_URL_S3`, with the two op:// credential pairs.
6. Only then migrate the other roots' state
   (README "Migrating an existing local state") and set up restic
   (`docs/hermes-backup-r2.md`).

Teardown is `tofu destroy`, and it should never be needed: `prevent_destroy` on
the state bucket, plus R2's refusal to delete a non-empty bucket, is the whole
guard. Removing `prevent_destroy` to "start clean" deletes every other root's
state.

If this root's local state is lost, the buckets are still there and the other
roots' state is unaffected — recovery is an import, not a rebuild:

```bash
tofu import 'cloudflare_r2_bucket.state'  '<account_id>/<state_bucket>'   # jurisdiction omitted = default
tofu import 'cloudflare_r2_bucket.backup' '<account_id>/<backup_bucket>'
tofu plan   # the lifecycle resource has no import; the plan adopts it and converges the whole lifecycle config
```

## Integration

- Consumes: the Cloudflare API (account-owned token from 1Password) and an `op`
  CLI session.
- Consumed by: `terraform/hermes` and `terraform/tailnet` through
  `AWS_ENDPOINT_URL_S3` + `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`;
  the restic job on the hermes VM by the same mechanism with the backup token.
- Ordering is one-way: apply this root first, migrate the others second. There
  is no cross-root data source — the bucket name is a literal in three places
  by necessity (backends cannot interpolate), so a rename means editing all
  three and migrating state.
