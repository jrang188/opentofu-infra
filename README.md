# opentofu-infra

OpenTofu configuration for personal infrastructure.

The `hermes` and `tailnet` roots manage a tailnet-only Hetzner Cloud VM and
its surrounding Tailscale configuration. They use separate state prefixes in
one GCS bucket. The `state-bucket` root manages that bucket independently.
Each root has its own lockfile.

> Until 2026-11-28 this repo also provisioned a 3-node Hetzner k3s cluster
> (kube-hetzner v3.0.1). That cluster was destroyed and its configuration,
> Packer templates, and runbooks were removed. They remain in git history if
> the cluster is ever rebuilt.

## OpenTofu state

Both workload roots use `gs://homelab-517600-tofu-state` in the
`homelab-517600` project:

- `terraform/hermes`: `opentofu-infra/hermes`
- `terraform/tailnet`: `opentofu-infra/tailnet`

For workstation access, set up Google Application Default Credentials with
`gcloud auth application-default login --project=homelab-517600`. The identity
running the backends needs `roles/storage.objectAdmin` on this bucket (or
equivalent access). The existing bucket administrator already has access.

OpenTofu encrypts workload state and saved plans with the passphrase in
`Development/opentofu-state-passphrase` in 1Password. With the 1Password CLI
signed in and the [direnv shell hook](https://direnv.net/docs/hook.html) enabled,
approve the repository's `.envrc` once from the repository root:

```bash
direnv allow
```

Entering the repo now loads the Nix environment and reads the passphrase from
1Password. Run plain `tofu`; leaving the repo unloads the environment. If
1Password was locked, unlock it and run `direnv reload`. You can also enter
the same environment with `nix-shell`. Keep the passphrase available on every
workstation and for as long as you need to recover older state or plans.

### Adopt the existing bucket

`terraform/state-bucket` uses local state so its management does not depend on
the bucket. Keep a protected backup of this root's state and restore it when
moving bucket administration to another machine.

From the repository root, use bucket administrator credentials and set
`TF_VAR_state_bucket_admin_email` to the account that holds the existing
bucket administrator grant. The example uses your active `gcloud` account;
use it only if it holds that grant.

```bash
export TF_VAR_state_bucket_admin_email="$(gcloud config get account)"
tofu -chdir=terraform/state-bucket init
tofu -chdir=terraform/state-bucket plan -out=adopt.tfplan
```

On first adoption, the plan should import the bucket and its existing
administrator grant without adding, changing, or deleting cloud resources.
Apply the reviewed plan with `tofu -chdir=terraform/state-bucket apply adopt.tfplan`.

### Migrate existing local state

Run the migration from the checkout that holds the authoritative local state.
Pause other runs, back up the state securely, and record the resource addresses
for each workspace. Confirm the destination prefixes are empty before the first
migration. Hermes state contains the reusable Tailscale auth key, so protect
local backups and old plans.

For unencrypted local state, use the temporary plaintext fallback below.
It lets `init -migrate-state` read the old files while still encrypting the
state it writes to GCS. Run from the repository root with the dev environment
loaded:

```bash
unset TF_ENCRYPTION
migration_encryption=$(cat <<'EOF'
method "unencrypted" "migration" {}
state {
  method = method.aes_gcm.encrypted
  fallback {
    method = method.unencrypted.migration
  }
}
EOF
)

TF_ENCRYPTION="$migration_encryption" tofu -chdir=terraform/hermes init -migrate-state
tofu -chdir=terraform/hermes state list

TF_ENCRYPTION="$migration_encryption" tofu -chdir=terraform/tailnet init -migrate-state
tofu -chdir=terraform/tailnet state list
```

The `state list` commands run without the fallback. Confirm they return the
same resource addresses as the local state for every workspace. Generate new
plans and review them before resuming applies. The migration itself needs no
infrastructure apply. On other checkouts, use `tofu init` after the
migration and confirm the expected state is present before planning. For
recovery, review the bucket's object versions before re-importing resources.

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

Confirm state ownership before managing the policy, DNS, settings, or Services
from another machine. Back up the existing policy and state before changes,
and inspect every planned change. The policy resource owns the entire policy,
including tags and SSH.

Two of the eight Services are ingest backends for the hermes VM rather than
user-facing apps: `svc:loki` (Loki HTTP on port 3100) and `svc:alloy` (Alloy
OTLP HTTP on port 4318). Hermes pushes its journal to Loki and its gateway
metrics to Alloy over Tailscale. Setup and verification are in
[`docs/hermes-observability.md`](docs/hermes-observability.md); neither ingress
requires authentication (accepted — any tailnet member can push).

Confirm the adoption before planning — this should list eleven addresses:

```bash
tofu state list
```

If state cannot be recovered, re-adopt the existing objects instead of creating
them. Do not apply against an empty state: it tries to overwrite the live
policy (which `tailscale_acl` refuses with "Overwrite Protected") and to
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
tofu init
tofu plan -out=tailnet.tfplan
tofu show tailnet.tfplan
# Only after reviewing and approving the complete plan:
tofu apply tailnet.tfplan
```

The saved plan and state may contain sensitive configuration; protect them.
To recover from an unwanted policy change, prepare and review a new plan using
the saved policy; restore state only using an appropriate recovery procedure.

Then rebuild or restart `tailscale-serve-services.service` on the host so it
advertises the endpoint; the auto-approver approves it.

Teardown deletes the Service objects (their MagicDNS names and VIPs) but not
the host's local endpoints — `tailscale serve clear svc:<name>` there.


## `terraform/hermes` — hermes agent VM

A single standalone Hetzner Cloud VM (`cx23`, `ubuntu-26.04`, `hel1` as
deployed; the variable defaults are `cx22`, `ubuntu-24.04`, `fsn1`) for the
always-on "hermes agent" daemon. Independent root module with its own state and
lockfile.

| | |
|---|---|
| Access | Tailscale only. The hcloud firewall has zero rules, so there is no public inbound on any port |
| SSH | Tailscale SSH (`ssh hermes.<magicdns-domain>`). The project SSH key is attached only at creation; the live VM's original key was deleted with the k3s teardown, so there is no Hetzner-key fallback on this server |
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
   `hermes_ssh_key_fingerprint`; it is attached only when a server is created
   and is ignored on the adopted live VM (its original key was deleted).
   Update the fingerprint if the key rotates.

### Usage

```bash
cp terraform/hermes/terraform.tfvars.example terraform/hermes/terraform.tfvars
```

Fill in `tailscale_magicdns_domain` (Tailscale admin console > DNS); the
sizing defaults are fine. Then:

```bash
cd terraform/hermes
tofu init
tofu plan -out=hermes.tfplan
tofu apply hermes.tfplan
```

The 1Password data source stores the auth key in state and passes it to
cloud-init through `hcloud_server.hermes.user_data` at server creation.

Verify and connect:

```bash
tailscale status | grep hermes
ssh hermes.tailXXXX.ts.net
```

Teardown: `tofu destroy` from `terraform/hermes`. The data volume is
delete-protected, so destroy fails until `delete_protection` is set to `false`
in `volume.tf` and applied — see "Data volume". Destroying the volume deletes
the agent's data.

Installing the hermes agent on the VM is a manual follow-up, not a Terraform
concern. The VM's Terraform-guaranteed properties are: it exists, it has no
public ingress, it is enrolled in the tailnet as `tag:hermes` with MagicDNS
and Tailscale SSH on, and it has a delete-protected data volume attached.

Host preparation done by hand so far is recorded in
[`docs/hermes-vm-bootstrap.md`](docs/hermes-vm-bootstrap.md): a non-sudo
`hermes` service account plus rootless Docker for the agent's terminal backend.
Neither is in Terraform state, so redo it after a destroy/apply.

### Data volume

`/home/hermes/.hermes` lives on a separate Hetzner Cloud Volume
(`hcloud_volume.hermes_data`, 50 GB by default), not on the 38 GB root disk, so
it can grow without changing the server type. Terraform creates, attaches,
formats, and protects the volume; mounting it and moving the existing data are
by hand. See [`docs/hermes-data-volume.md`](docs/hermes-data-volume.md) for the
fstab/systemd setup, the one-time migration, growth, and teardown.

The volume is **not** covered by Hetzner server backups or snapshots, and there
is no recurring backup of `.hermes` yet.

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

`terraform_validate` initializes providers with `tofu init -backend=false`
on first run, so it needs network access but no GCS credentials. Later runs
reuse the cached `.terraform/`.

### Operational notes

- **`delete_protection` is still off.** Flip it on once the agent's data lives
  on the VM (TODO in `terraform/hermes/hermes.tf`).
