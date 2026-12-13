# Secrets via 1Password; the provider authenticates through the local `op`
# CLI session. Ephemeral only where the consuming argument accepts it.

locals {
  onepassword_vault = "Development"
}

# --- hcloud provider auth (ephemeral — never touches state) ----------------

ephemeral "onepassword_item" "hcloud_token" {
  vault = local.onepassword_vault
  title = "hetzner-cloud-api-token"
}

# --- VM access + tailnet enrolment (plain data sources) --------------------

data "onepassword_item" "tailscale_auth_key" {
  vault = local.onepassword_vault
  title = "tailscale-auth-key-hermes"

  # Dedicated key for this VM: auth keys are bound to their tags at creation,
  # so reusing one with a different tag would enrol the VM under the wrong ACL
  # identity. Requirements: reusable + non-ephemeral (ephemeral keys reap
  # offline nodes), created with tag:hermes in the Tailscale admin console,
  # stored here. This data source records the credential in state; the server
  # uses it for cloud-init on creation.
}
