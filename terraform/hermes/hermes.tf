# ---------------------------------------------------------------------------
# hermes: standalone tailnet-only VM for the always-on agent daemon
# ---------------------------------------------------------------------------
# No public inbound (empty firewall rule set), no private network, no
# Kubernetes. The agent itself is installed manually; Terraform stops at
# "VM exists and is on the tailnet".

# --- Firewall: zero rules = default-deny inbound; egress is unfiltered -----

resource "hcloud_firewall" "hermes" {
  name = "${var.hermes_server_name}-tailnet-only"
}

# --- SSH key: reference the project's existing key --------------------------
# Hetzner rejects duplicate keys per project (uniqueness_error), and the
# operator's key is already registered. Look it up instead of creating a
# second copy. Update the fingerprint if the key is ever rotated.

data "hcloud_ssh_key" "hermes" {
  fingerprint = var.hermes_ssh_key_fingerprint
}

# --- The VM ----------------------------------------------------------------

resource "hcloud_server" "hermes" {
  name        = var.hermes_server_name
  server_type = var.hermes_server_type
  image       = var.hermes_image
  location    = var.hermes_location

  ssh_keys     = [data.hcloud_ssh_key.hermes.id]
  firewall_ids = [hcloud_firewall.hermes.id]

  labels = {
    provisioner = "terraform"
    role        = "hermes"
  }

  # cloud-init: install tailscale and enrol in the tailnet on first boot.
  # Via install.sh, NOT the distro package: on Ubuntu 26.04 that is the
  # confined snap, whose tailscaled cannot run Tailscale SSH as root
  # ("operation not permitted").
  # --ssh = Tailscale SSH; --accept-dns=true = MagicDNS on (fine here — there
  # is no etcd peer-TLS constraint on this VM).
  user_data = <<-EOT
    #cloud-config
    package_update: true
    runcmd:
      - curl -fsSL https://tailscale.com/install.sh | sh
      - >-
        tailscale up
        --auth-key=${data.onepassword_item.tailscale_auth_key.credential}
        --hostname=${var.hermes_server_name}
        --advertise-tags=${var.hermes_tailscale_tag}
        --ssh
        --accept-dns=true
    EOT

  # The live server predates the install.sh `user_data` fix, and the Hetzner
  # SSH key it was created with (id 116815800, fingerprint 07:df:…) was later
  # deleted from the project. Both arguments are create-only, so comparing
  # them to the current config would force a replacement of the server that
  # holds the agent's data. Ignore drift on this adopted server; a deliberate
  # rebuild still uses the current `user_data` and `ssh_keys` at creation.
  lifecycle {
    ignore_changes = [user_data, ssh_keys]
  }

  # TODO: set `delete_protection = true` once the agent install and its data
  # live on this box; unprotected until then. No private network either — a
  # tailnet-only standalone VM doesn't need one, and adding one would force
  # a server rebuild.
}

# Firewall attached via `firewall_ids` (a separate hcloud_firewall_attachment
# would double-attach the same firewall).
