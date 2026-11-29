variable "service_tag" {
  description = "Tailscale tag every Service in this module carries. Must be listed in tagOwners and be the key of the ACL's tag-based grant and autoApprover."
  type        = string
  default     = "tag:homelab-svc"

  validation {
    condition     = can(regex("^tag:[a-z0-9\\-]+$", var.service_tag))
    error_message = "service_tag must be a Tailscale tag, such as tag:homelab-svc."
  }

  nullable = false
}
