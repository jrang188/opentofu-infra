# opentofu-infra

OpenTofu configuration for personal infrastructure.

This repo currently manages one thing: a single standalone, tailnet-only
Hetzner Cloud VM that runs the always-on `hermes` agent.

> Until 2026-11-28 this repo also provisioned a 3-node Hetzner k3s cluster
> (kube-hetzner v3.0.1). That cluster was destroyed and its configuration,
> Packer templates, and runbooks were removed. They remain in git history if
> the cluster is ever rebuilt.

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
3. **The `ssh-key` item in the `Development` vault** (its `public_key` field).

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

### Development

Formatting, validation, linting, and a security scan run via
[pre-commit](https://pre-commit.com) on every commit:

```bash
pre-commit install
```

`terraform_fmt` and `terraform_validate` use whatever is already on `PATH`
(`tofu` and `terraform` both are). `terraform_tflint` and `terraform_trivy`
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

`terraform_validate` does a real `tofu init` on first run — it needs network
access and is the slowest hook. Later runs reuse the cached `.terraform/`.

### Operational notes

- **State is local and unencrypted.** It contains the Tailscale auth key via
  `hcloud_server.hermes.user_data`. Consider
  [OpenTofu state encryption](https://opentofu.org/docs/language/state/encryption/),
  supplied via the `TF_ENCRYPTION` environment variable so no passphrase lands
  in the repo. Easiest to enable before the first apply.
- **`delete_protection` is still off.** Flip it on once the agent's data lives
  on the VM (TODO in `terraform/hermes/hermes.tf`).
