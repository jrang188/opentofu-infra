terraform {
  encryption {
    key_provider "pbkdf2" "state_key" {
      passphrase = var.state_encryption_passphrase
    }

    method "aes_gcm" "encrypted" {
      keys = key_provider.pbkdf2.state_key
    }

    state {
      method = method.aes_gcm.encrypted
    }

    plan {
      method   = method.aes_gcm.encrypted
      enforced = true
    }
  }
}

variable "state_encryption_passphrase" {
  description = "Passphrase from 1Password for OpenTofu state and plan encryption."
  type        = string
  sensitive   = true
  ephemeral   = true
  nullable    = false
}
