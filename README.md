# opentofu-infra

OpenTofu configuration for personal infrastructure.

This repo manages three independent things: a single standalone, tailnet-only
Hetzner Cloud VM that runs the always-on `hermes` agent, tailnet policy,
DNS, settings, and Services (`svc:` objects), and the Cloudflare R2 buckets
that hold OpenTofu state and the hermes backup. Each is its own root module
with its own state and lockfile.

> Until 2026-11-28 this repo also provisioned a 3-node Hetzner k3s cluster
> (kube-hetzner v3.0.1). That cluster was destroyed and its configuration,
> Packer templates, and runbooks were removed. They remain in git history if
> the cluster is ever rebuilt.

## `terraform/r2` — state and backup buckets

Two Cloudflare R2 buckets, both held inside the R2 free tier (10 GB-month of
Standard storage, 1M Class A / 10M Class B operations per month, free egress):

| Bucket | Purpose |
|---|---|
| `tofu-state` | `backend "s3"` target for `terraform/hermes` and `terraform/tailnet` |
| `hermes-backup` | restic repository for the hermes VM (see [`docs/hermes-backup-r2.md`](docs/hermes-backup-r2.md)) |

This is the **bootstrap root**: it has no `backend` block, because it creates
the bucket the other two roots keep their state in. Its own state stays local
(`terraform/r2/terraform.tfstate`) and holds no secret — the Cloudflare API
token is an `ephemeral` resource.

### Prerequisites

1. **R2 enabled on the Cloudflare account.** Enabling it requires a payment
   method on file even if usage stays inside the free tier; the account ID is
   under R2 > Account details.
2. **One account API token** with the single permission group
   `Workers R2 Storage Write`, stored in the 1Password `Development` vault as
   `cloudflare-r2-api-token` in the `credential` field. Consumed as an
   `ephemeral` resource, so it never reaches state. Create it from the R2 page
   (Manage API tokens); that page is the only place Cloudflare shows the value.
3. **Two R2 S3 credential pairs**, one per bucket, created the same way with
   the "Object Read & Write" permission scoped to that single bucket:
   `r2-tofu-state` and `r2-hermes-backup`. Access Key ID goes in the item's
   `username` field, Secret Access Key in `credential`.
4. **`.env.tofu`** at the repo root: copy `.env.tofu.example` and paste the
   two op:// references plus the `s3_endpoint` output. Gitignored; every
   `tofu` command against a remote state runs through it.

### Usage

```bash
cd terraform/r2
cp terraform.tfvars.example terraform.tfvars   # fill in cloudflare_account_id
tofu init
tofu plan -out=r2.tfplan
tofu apply r2.tfplan
tofu output s3_endpoint                        # -> AWS_ENDPOINT_URL_S3 in .env.tofu
```

Next step is **not** `tofu init` in the other roots: they cannot reach the state
bucket until it exists, and their `tofu init` is the state migration. Follow
"State backend" → "Migrating an existing local state" below.

`terraform.tfvars` here holds only the account ID and bucket names, so it is
committable in the same way as `terraform/hermes/terraform.tfvars` — nothing in
it is a secret.

`cloudflare_r2_bucket.state` carries `prevent_destroy`. R2 also refuses to
delete a non-empty bucket, so this root cannot take the state of the other two
down by accident.

### Limits that shape the design

- **R2 implements no S3 versioning API** (`PutBucketVersioning` /
  `GetBucketVersioning` are unimplemented), so the state bucket has no
  previous-object history. A truncated or corrupted state object has to come
  from the backup instead — hence the local state copy and
  `docs/hermes-backup-r2.md`.
- **`location` is fixed at creation.** It is a hint, not a guarantee, and
  changing it on a live bucket plans a replace that `prevent_destroy` blocks.
  The default `weur` is chosen for the Hetzner `fsn1` writer.
- **Access is entirely token-based.** R2 has no bucket policies or ACLs, so the
  only thing standing between a leaked credential and the state is the token's
  bucket scope. Keep the two tokens separate and bucket-scoped.

## State backend

Both live roots keep state in `tofu-state` over the S3 API. The backend blocks
are deliberately **partial**: bucket and key are literal, while the endpoint and
credentials come from the environment. Backends cannot interpolate variables,
so the endpoint — and with it the account ID — lives only in `.env.tofu`, which
is also the only home for `TF_ENCRYPTION`.

```bash
cd terraform/hermes      # or terraform/tailnet
op run --env-file=../../.env.tofu -- tofu plan
```

`tofu init -backend=false` (what the `terraform_validate` pre-commit hook runs)
needs none of that, so commits and reviews stay credential-free.

### Migrating an existing local state

The migration moves the state of a root that has already been applied, so run
it where that state currently lives, and do not run it against an empty
directory:

```bash
cd terraform/hermes
tofu state list                       # non-empty, and the count you expect
cp terraform.tfstate terraform.tfstate.pre-r2-backup
op run --env-file=../../.env.tofu -- tofu init -migrate-state
tofu state list                       # same objects, now read from R2
op run --env-file=../../.env.tofu -- tofu plan   # expect: no changes
```

`TF_ENCRYPTION` comes from `.env.tofu`, like everything else here — `op run`
exports it for the whole command, including the `init` that reads the old local
state.

The local copy is not garbage: with no bucket versioning, it is the only
pre-migration snapshot. Keep it until the backup runbook is in place.

### Locks and recovery

`use_lockfile = true` uses R2's conditional PUT (`If-None-Match`) instead of
DynamoDB. A stuck lock is released with `tofu force-unlock <id>` and, if the
object is still there, by deleting `<key>.tflock` from the bucket. One known
upstream caveat: a lock write whose response is lost can 412 against itself on
retry and stay held ([opentofu#4405](https://github.com/opentofu/opentofu/issues/4405)).

## `terraform/tailnet` — Tailscale configuration

The root manages the complete tailnet policy in `policy.hujson`, complete DNS
configuration, supported tailnet-wide settings, and the Services below. The
existing broad network grant is preserved; changing access is a separate
policy decision. Policy changes affect the entire tailnet.

The `svc:` names that `../homelab-nix` hosts expose (`miniflux.<tailnet>.ts.net`,
`grafana.<tailnet>.ts.net`). A node can advertise a Service endpoint but cannot
create the Service object, so those live here.

New services use `tag:homelab-svc`, which is the key of the policy's tag-based
grant and auto-approver:

```json
"grants": [
  { "src": ["autogroup:member"], "dst": ["tag:homelab-svc"], "ip": ["*"] }
],
"autoApprovers": {
  "services": { "tag:homelab-svc": ["tag:homelab"] }
}
```

Miniflux also uses the shared service tag. Adding an app therefore changes no
policy: one entry in `local.services`
(`services.tf`) plus `homelab.tailscaleServices.<name>.port` in `homelab-nix`.

### Prerequisites

- A tailnet **API access token** (admin console → Settings → Keys → API access
  token), stored in the 1Password `Development` vault as `tailscale-api-key`
  in the `credential` field. Consumed as an `ephemeral` resource, so it never
  reaches state.
- Ensure the 1Password token has the permissions needed to read and manage
  the policy, DNS, settings, and services.

### Usage

The policy, DNS, settings, and all eight Services are managed in state kept in
Cloudflare R2 (see "State backend"). Every command below runs through
`op run --env-file=../../.env.tofu` so the backend gets its S3 credentials;
`.env.tofu` also carries `TF_ENCRYPTION` if you use it. Keep that state safe
and confirm state ownership before managing these objects from another machine.
Back up the existing policy and state before changes, and inspect every planned
change. The policy resource owns the entire policy, including tags and SSH.

Two of the eight Services are ingest backends for the hermes VM rather than
user-facing apps: `svc:loki` (Loki HTTP on port 3100) and `svc:alloy` (Alloy
OTLP HTTP on port 4318). Hermes pushes its journal to Loki and its gateway
metrics to Alloy over Tailscale. Setup and verification are in
[`docs/hermes-observability.md`](docs/hermes-observability.md); neither ingress
requires authentication (accepted — any tailnet member can push).

Confirm the adoption before planning — this should list eleven addresses
(prefix each command with `op run --env-file=../../.env.tofu --`):

```bash
tofu state list
```

If the local state is lost or replaced, re-adopt the existing objects instead
of creating them. Do not apply against an empty state: it tries to overwrite the
live policy (which `tailscale_acl` refuses with "Overwrite Protected") and to
re-create Services that already exist.

```bash
tofu import tailscale_acl.tailnet acl
tofu import tailscale_tailnet_settings.tailnet tailnet_settings
tofu import tailscale_dns_configuration.tailnet dns_configuration
for name in alloy glance grafana karakeep loki miniflux paperless pocket-id; do
  tofu import "tailscale_service.this[\"$name\"]" "svc:$name"
done
```

```bash
cd terraform/tailnet
op run --env-file=../../.env.tofu -- tofu init
op run --env-file=../../.env.tofu -- tofu plan -out=tailnet.tfplan
tofu show tailnet.tfplan
# Only after reviewing and approving the complete plan:
op run --env-file=../../.env.tofu -- tofu apply tailnet.tfplan
```

The saved plan may contain sensitive configuration; protect it and keep
state encryption enabled as described in Operational notes. To recover
from an unwanted policy change, prepare and review a new plan using the saved
policy; restore state only using an appropriate state recovery procedure.

Then rebuild or restart `tailscale-serve-services.service` on the host so it
advertises the endpoint; the auto-approver approves it.

Teardown deletes the Service objects (their MagicDNS names and VIPs) but not
the host's local endpoints — `tailscale serve clear svc:<name>` there.


## `terraform/hermes` — hermes agent VM

A single standalone Hetzner Cloud VM (`cx22`, `ubuntu-24.04`, `fsn1` by
default) for the always-on "hermes agent" daemon. Independent root module with
its own state and lockfile.

| | |
|---|---|
| Access | Tailscale only. The hcloud firewall has zero rules, so there is no public inbound on any port |
| SSH | Tailscale SSH (`ssh hermes.<magicdns-domain>`); the operator's public key is also registered with Hetzner as a fallback |
| Agent install | **Out of scope for Terraform.** Provisioning stops at "VM exists and is on the tailnet" |

### Prerequisites

1. **OpenTofu `~> 1.12`**, an `op` CLI session (all secrets come from
   1Password via the provider; nothing on disk), and the machine must be
   logged in to the same tailnet to reach the VM afterwards.
2. **A dedicated Tailscale auth key for this node.** It must be **reusable and
   non-ephemeral** — ephemeral keys reap nodes when they go offline, which would
   kill the VM's tailnet identity — and must be created tagged `tag:hermes`.
   Create it in the Tailscale admin console, then add `tag:hermes` to
   `tagOwners` in the Tailnet ACL policy, and store the key in the 1Password
   `Development` vault under the title `tailscale-auth-key-hermes`.
   Do not reuse a key created for another tag: auth-key tags are fixed at
   creation.
3. **The existing Hetzner project SSH key**, identified by
   `hermes_ssh_key_fingerprint`. Update the fingerprint if the key rotates.

### Usage

```bash
cp terraform/hermes/terraform.tfvars.example terraform/hermes/terraform.tfvars
```

Fill in `tailscale_magicdns_domain` (Tailscale admin console > DNS); the
sizing defaults are fine. Then:

```bash
cd terraform/hermes
op run --env-file=../../.env.tofu -- tofu init
op run --env-file=../../.env.tofu -- tofu plan -out=hermes.tfplan
op run --env-file=../../.env.tofu -- tofu apply hermes.tfplan
```

The auth key appears in the plan under `hcloud_server.hermes.user_data` — it is
passed to cloud-init, so it is unavoidably readable in state.

Verify and connect:

```bash
tailscale status | grep hermes
ssh hermes.tailXXXX.ts.net
```

Teardown: `tofu destroy` from `terraform/hermes` — nothing else references this
VM.

Installing the hermes agent on the VM is a manual follow-up, not a Terraform
concern. The VM's only Terraform-guaranteed properties are: it exists, it has no
public ingress, and it is enrolled in the tailnet as `tag:hermes` with MagicDNS
and Tailscale SSH on.

Host preparation done by hand so far is recorded in
[`docs/hermes-vm-bootstrap.md`](docs/hermes-vm-bootstrap.md): a non-sudo
`hermes` service account plus rootless Docker for the agent's terminal backend.
Neither is in Terraform state, so redo it after a destroy/apply.

The by-hand observability setup — `node_exporter`, Alloy journal shipping to
`svc:loki`, and Hermes OTLP export to `svc:alloy` — is recorded in
[`docs/hermes-observability.md`](docs/hermes-observability.md). Also manual, so
redo it after a destroy/apply.

### Development

Formatting, validation, linting, and a security scan can run via
[pre-commit](https://pre-commit.com) on every commit:

```bash
pre-commit install
```

`terraform_fmt` and `terraform_validate` are configured to use `tofu` on
`PATH`. `terraform_tflint` and `terraform_trivy`
need their own binaries, not installed by pre-commit itself:

```bash
nix-env -iA nixpkgs.tflint nixpkgs.trivy
```

If you manage packages declaratively via home-manager, add `pkgs.tflint` and
`pkgs.trivy` to `home.packages` there instead — the command above is the
quick path.

Run against everything once, before the first real commit:

```bash
pre-commit run --all-files
```

`terraform_validate` does a real `tofu init -backend=false` on first run — it
needs network access for providers and is the slowest hook, but it never
touches the R2 backend, so no credentials or `.env.tofu` are needed to commit.
Later runs reuse the cached `.terraform/`.

### Operational notes

- **State is in Cloudflare R2** (`tofu-state`), which encrypts objects at rest
  and keeps no previous versions. It still contains the Tailscale auth key via
  `hcloud_server.hermes.user_data`, and the R2 token that can read it is the
  only control in front of it. Keep
  [OpenTofu state encryption](https://opentofu.org/docs/language/state/encryption/)
  on as well, supplied via `TF_ENCRYPTION` in `.env.tofu` so no passphrase
  lands in the repo: bucket-level encryption does not cover a leaked token, and
  state-level encryption does.
- **`delete_protection` is still off.** Flip it on once the agent's data lives
  on the VM (TODO in `terraform/hermes/hermes.tf`).
