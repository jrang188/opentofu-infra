# Handoff — hermes observability (2026-12-05)

State of the "observability for the hermes VM" work at end of session. This
was a planning session: no file was changed in this repo or in
`../homelab-nix`, and nothing was applied to either host. Everything
actionable is in "Next steps"; the rest is context for the session that
picks it up.

## Goal

Feed the hermes VM's host metrics, journal logs, and Hermes gateway health
into the stack already running on liberty-prime (Prometheus, Loki, Grafana,
Alertmanager, Alloy), over Tailscale only. No new stack, no public inbound.

Most of the work lands in `../homelab-nix`; this repo contributes two
Tailscale Services and the by-hand steps for the VM.

## What was found (read-only checks, 2026-12-05)

### hermes (`100.125.19.33`, `hermes.tail8255cc.ts.net`)

- Ubuntu 26.04.1, `cx23` in `hel1`, 3.8 GB RAM. Root disk 38 GB with 25 GB
  used (70%); journal is 44.9 MB.
- No metrics or log agent installed: dpkg has no package matching
  `prometheus`, `node_exporter`, `alloy`, or `grafana`.
- `hermes-gateway.service` is a systemd **user** unit under
  `user@1000.service` (user `hermes`), `Restart=always`, output to the
  journal. Its unit file is
  `~hermes/.config/systemd/user/hermes-gateway.service`.
- Hermes Agent v0.23.6. `hermes monitoring status` reports: health export
  enabled, metrics every 60 s, **OTLP endpoint not configured, OTel SDK not
  installed**. `~hermes/.hermes/config.yaml` already has
  `monitoring.gateway_health_export.enabled: true` and
  `monitoring.export.otlp.enabled: true`.
- `tailscale serve` already proxies `https://hermes.tail8255cc.ts.net/` to
  the dashboard on `127.0.0.1:9119`.
- Syncthing and rootless Docker also run on the VM; neither is covered by
  this plan.
- Tailscale SSH from the operator machine works (`ssh root@hermes…`), with a
  direct connection.

### liberty-prime (`homelab-nix`, `modules/observability/default.nix`)

- Prometheus `9090`, Loki `3100`, Grafana `3000`, Alertmanager `9093`, Alloy
  `12345`: all bound to `127.0.0.1`, so nothing on the tailnet can reach
  Prometheus or Loki today.
- Loki runs with `auth_enabled = false` and 14-day retention.
- Prometheus scrapes eight targets, all loopback. `node` is
  `127.0.0.1:9100`; the others are prometheus, alloy, smartctl,
  alertmanager, loki, grafana, miniflux.
- Alert routing is Discord, plus a Healthchecks deadman fed by the
  always-firing `Watchdog` alert.
- One provisioned dashboard (`liberty-prime`).
- Grafana datasources: `prometheus` and `loki`, both healthy. A stale
  `loki-1` (empty URL, failing health check) was found during this session
  and deleted by the user afterwards; it was not in the Nix provisioning.
- Deploys are pull-based: merging to `main` publishes
  `deploy-liberty-prime`, and the host upgrades within about 15 minutes.

### Which existing alerts already cover hermes

- `NodeDown`, `DiskFillingUp`, `DiskFillingUpFast`, `MemoryPressure`, and
  `FailedSystemdUnit` select on `job="node"` or `{{ $labels.instance }}`, so
  a hermes target in the `node` job is alerted on with no new rule.
- `LogPipelineSilent` is a Loki rule hard-coded to `{host="liberty-prime"}`;
  hermes needs its own variant.
- Nothing alerts on the gateway itself. It is a user unit, so the
  node_exporter systemd collector does not see it.

## Decisions (agreed with the user)

- **Reuse the liberty-prime stack.** Nothing new is built on the
  observability side.
- **Two new Tailscale Services**, created in `terraform/tailnet`: `svc:loki`
  for the journal push and `svc:alloy` for Hermes's OTLP export. Both stay
  behind `tailscale serve`, so Loki and Alloy keep listening on loopback.
  The names are proposals; nothing is created yet.
- **No authentication on those two ingresses.** Accepted by the user. Loki
  has none today, and the OTLP receiver will have none, so any tailnet
  member can push to them.
- **Gateway health comes from Hermes itself**, through its OTLP exporter
  ([gateway monitoring docs][hermes-monitoring]), not from a hand-written
  probe script. The exporter ships state, counts, and error codes only.
- **Hermes-side steps are manual**, recorded in a new
  `docs/hermes-observability.md`. Reason given by the user: there is no
  backup of the VM and OpenTofu must not recreate it.
- **`user_data` in `terraform/hermes/hermes.tf` stays untouched.** As far as
  this session knows, the hcloud provider treats `user_data` as create-only,
  so an edit would make every later plan propose replacing the VM. The
  registry docs fetched did not state this explicitly; confirm with a plan
  before relying on it.
- **Traces are dropped.** There is no Tempo.
- **Cron alerts are left out** unless the user says Hermes cron jobs are in
  use.
- **No log filtering for now.** Measure the volume hermes pushes after a day
  or two, then decide. Loki keeps 14 days on a disk with no backups.

## Next steps (in order)

1. **Snapshot hermes in Hetzner.** There is no backup, and steps 4 and 5
   change the VM.
2. **Add the two Services** to `local.services` in
   `terraform/tailnet/services.tf`, both with `var.service_tag`. Plan and
   apply from `terraform/tailnet`; the plan should show exactly two
   additions. The existing wildcard grant covers hermes, so no policy change
   is needed. Keep the README in step with it: the import loop, "all six
   Services", and "should list nine addresses".
3. **Extend the stack in `../homelab-nix`:**
   - `modules/observability/default.nix`: an OTLP receiver in Alloy, bound
     to loopback and published as `svc:alloy`, forwarding Hermes metrics to
     local Prometheus by remote write; `svc:loki` pointed at Loki's port;
     the hermes `node_exporter` target added to the `node` job.
   - `modules/observability/alerts.yml`: gateway down, gateway stopped
     exporting, platform bridge down, previous exit was an OOM kill,
     critical memory pressure.
   - The Loki rules: a `LogPipelineSilent` variant for hermes.
   - `modules/observability/dashboards/hermes.json`: a small dashboard.
   - Update `modules/codemap.md` (module inventory and listener map) and
     extend `tests/vm/observability.nix` if it covers the new listeners.
4. **Set up hermes by hand**, then record it in
   `docs/hermes-observability.md`:
   - Install `node_exporter` and Alloy, listening on the VM's Tailscale
     address only.
   - Point Alloy's journal output at `svc:loki`, using the same labels as
     liberty-prime's journal pipeline (`host`, `unit`, `identifier`,
     `level`).
   - Set `monitoring.export.otlp.endpoint` to the `svc:alloy` URL and
     install the optional OTLP dependency.
5. **Verify end to end:**
   - `hermes monitoring status` shows a configured endpoint.
   - Prometheus returns the `hermes_gateway_*` series.
   - Loki returns `{host="hermes"}` entries.
   - The listener sweep on liberty-prime shows nothing new outside loopback:
     `ss -ltnH | awk '{print $4}' | grep -vE '^(127\.0\.0\.1|\[::1\])'`.

## Things to confirm during implementation

- **Service before endpoint.** `tailscale serve` exits 0 even when the
  `svc:` object does not exist, so step 2 must be applied before
  liberty-prime advertises anything.
- **Alloy listener defaults.** The new OTLP listener must be pinned to
  loopback; the module already does this for Alloy's own HTTP server.
- **Gateway restart.** Installing the OTLP dependency may need a gateway
  restart before exports start.
- **Metric names.** Hermes documents `hermes.gateway.up`; the Prometheus
  form is expected to be `hermes_gateway_up` with attributes as labels.
  Check the real names before writing alerts.
- **Target label.** liberty-prime's `node` target is labelled
  `127.0.0.1:9100`. Decide whether hermes gets `instance="hermes"` by
  relabelling, and leave the liberty-prime label alone so existing dashboard
  queries and alert history keep working.
- **Alloy components.** The Grafana docs list `otelcol.receiver.otlp`,
  `prometheus.remote_write`, and `loki.source.api`. No configuration was
  written or validated in this session.

## Open questions

- **Backups.** `delete_protection` is still off on `hcloud_server.hermes`
  (README "Operational notes") and the VM has no backup, while agent data
  now lives on it. The snapshot in step 1 is a one-off, not a backup.
- **hermes disk at 70%.** The existing alert fires at 15% free; nothing in
  this plan watches growth on the VM.

[hermes-monitoring]: https://hermes-agent.nousresearch.com/docs/developer-guide/gateway-monitoring
