output "services" {
  description = "Managed Tailscale Services, keyed by short name: svc name, VIPs, and ports."
  value = {
    for name, svc in tailscale_service.this : name => {
      name  = svc.name
      addrs = svc.addrs
      ports = svc.ports
    }
  }
  sensitive = false
}
