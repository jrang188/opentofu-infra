config {
  # Lint only this repo's own root modules; do not descend into downloaded
  # modules or providers.
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
