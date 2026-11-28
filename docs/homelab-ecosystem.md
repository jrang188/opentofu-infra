# Homelab ecosystem

This repo used to provision a 3-node Hetzner k3s cluster that, together with a
home agent node from `homelab-nix` and workloads from `homelab-k8s`, formed a
small k8s homelab. The cluster was destroyed on 2026-11-28; the `terraform/k3s`
root, its Packer templates, and its runbooks were removed from this repo. They
remain in git history.

The only infrastructure this repo still provisions is `terraform/hermes/`: a
standalone, tailnet-only Hetzner Cloud VM for the `hermes` agent.

## Tailscale tag convention

Node identity in the Tailnet ACL uses `tag:<role>` (optionally
`tag:<role>-<location>`). The hermes VM advertises `tag:hermes`, which must be
listed in the Tailnet ACL `tagOwners` before the VM can enrol cleanly. The auth
key stored in 1Password was created with that tag; auth-key tags are fixed at
creation, so the key cannot be reused for a different role.

## Secrets flow

- **opentofu-infra**: the `onepassword` provider reads the hcloud token, SSH
  key, and Tailscale auth key through the local `op` CLI session. State is local
  and unencrypted; the auth key lands in state through cloud-init `user_data`.

The `homelab-nix` / `homelab-k8s` contracts (k3s agent join, private-route
advertisement, ESO bootstrap Secret) applied to the destroyed cluster and are
no longer maintained here.
