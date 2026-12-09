# ---------------------------------------------------------------------------
# Data volume: /home/hermes/.hermes lives here, not on the 38 GB root disk.
# ---------------------------------------------------------------------------
# Attach + format happen once, at creation. `automount = false` because the
# mount is written into /etc/fstab by hand, not by Hetzner's cloud-init; see
# docs/hermes-data-volume.md for the mount, migration, growth, and teardown
# procedures.

resource "hcloud_volume" "hermes_data" {
  name              = "${var.hermes_server_name}-data"
  size              = var.hermes_data_volume_size
  server_id         = hcloud_server.hermes.id
  format            = "ext4"
  automount         = false
  delete_protection = true # refuses a `tofu destroy` while the agent's data is on it

  labels = {
    provisioner = "terraform"
    role        = "hermes"
  }
}
