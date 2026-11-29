variable "service_tag" {
  description = "Tailscale tag used by new Services. Must match tagOwners, the grant, and the auto-approver in policy.hujson."
  type        = string
  default     = "tag:homelab-svc"

  validation {
    condition     = can(regex("^tag:[a-z0-9\\-]+$", var.service_tag))
    error_message = "service_tag must be a Tailscale tag, such as tag:homelab-svc."
  }

  nullable = false
}
