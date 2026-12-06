# hermes observability setup (manual)

Date: 2026-12-05
Status: applied 2026-12-06 to the running VM (Hetzner image `465406235`).
All three steps are installed and verified; this stays as the rebuild script.
Host: `hermes` (100.125.19.33), `hermes.tail8255cc.ts.net`
Scope: manual steps after `terraform/tailnet` has created `svc:loki` and
`svc:alloy`. Nothing here is in Terraform state; redo it after a
destroy/apply.

## Goal

Feed the hermes VM into the stack already running on liberty-prime, over
Tailscale only:

- **Host metrics** → liberty-prime Prometheus (`node_exporter`).
- **journal logs** → liberty-prime Loki (Alloy `loki.source.journal`).
- **Hermes gateway health** → liberty-prime Alloy OTLP → Prometheus (Hermes
  `monitoring.export.otlp`).

This repo contributes the two Tailscale Services (`svc:loki`, `svc:alloy`) and
this runbook. **Neither ingress has authentication** — accepted, so any
tailnet member can push.

## Order

**Snapshot the VM first** (see the next section), then **apply
`terraform/tailnet`** before advertising anything. The two Services are
already in state; this ordering matters if the tailnet is rebuilt. `tailscale
serve` exits 0 even when the `svc:` object does not exist, so the host can
silently advertise nothing while appearing to succeed. Apply it, then deploy
the `homelab-nix` changes so liberty-prime advertises both endpoints and runs
the OTLP receiver / remote-write path. Confirm on liberty-prime that the serve
config lists both endpoints (the objects themselves are confirmed by the
OpenTofu plan/apply):

```bash
tailscale serve status
```

A serve run that races approval exits 0 and leaves the VIP answering 503 —
it does not recover on its own. If either endpoint 503s, re-run its
`tailscale serve --service=...` line (or
`systemctl restart tailscale-serve-services` on liberty-prime) and retest.
The proxy config was not the problem.

```bash
curl -fsS -o /dev/null -w '%{http_code}\n' https://loki.tail8255cc.ts.net/ready
curl -fsS -o /dev/null -w '%{http_code}\n' -X POST \
  -H 'Content-Type: application/json' -d '{}' \
  https://alloy.tail8255cc.ts.net/v1/metrics
```

## Prerequisite: snapshot the VM

There is no backup of this VM, and the steps below change it. Snapshot first:

```bash
hcloud server create-image hermes --type snapshot \
  --description "pre-observability-$(date +%F)"
```

Adjust the server name if it is not `hermes`.

## Step 1: node_exporter on the VM

```bash
apt-get update && apt-get install -y prometheus-node-exporter
```

Ubuntu's package listens on `0.0.0.0` and does **not** enable the systemd
collector by default. Bind it to the VM's Tailscale IPv4 only and turn on the
collectors liberty-prime uses (`enabledCollectors = [ "systemd" "processes" ]`):

```bash
TS_IP=$(tailscale ip -4)
```

Set this `ARGS` line in `/etc/default/prometheus-node-exporter` — replace an
existing `ARGS` line if there is one, otherwise append:

```
ARGS="--web.listen-address=${TS_IP}:9100 --collector.systemd --collector.processes"
```

Because the listener address only exists after `tailscaled` has assigned the
Tailscale IP, order the unit after it and let it retry if it starts too early:

```bash
mkdir -p /etc/systemd/system/prometheus-node-exporter.service.d
cat >/etc/systemd/system/prometheus-node-exporter.service.d/override.conf <<'EOF'
[Unit]
After=tailscaled.service
Wants=tailscaled.service

[Service]
Restart=always
RestartSec=5
EOF
systemctl daemon-reload
systemctl enable --now prometheus-node-exporter
systemctl restart prometheus-node-exporter
```

Verify locally — both the basics and the systemd collector. The listener is on
the Tailscale IP, so use `${TS_IP}`, not `127.0.0.1`:

```bash
curl -fsS "http://${TS_IP}:9100/metrics" | head
curl -fsS "http://${TS_IP}:9100/metrics" | grep -q node_systemd_unit_state
```

Prometheus on liberty-prime scrapes `hermes.tail8255cc.ts.net:9100`; the target
is already in the `node` job, labelled `instance="hermes"`. No liberty-prime
change is needed for this step.

Note: `hermes-gateway.service` is a systemd **user** unit, so the systemd
collector still will not see it (it covers system units). The Hermes OTLP
alerts cover the gateway itself; the systemd collector is what feeds the
existing `FailedSystemdUnit` alert for everything else.

## Step 2: Alloy on the VM (journal → Loki)

Install from the Grafana apt repo (keyring, source list, package):

```bash
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://apt.grafana.com/gpg.key \
  -o /etc/apt/keyrings/grafana.asc
chmod a+r /etc/apt/keyrings/grafana.asc
cat >/etc/apt/sources.list.d/grafana.list <<'EOF'
deb [signed-by=/etc/apt/keyrings/grafana.asc] https://apt.grafana.com stable main
EOF
apt-get update
apt-get install -y alloy
```

Give the `alloy` user read access to the journal:

```bash
usermod -aG adm,systemd-journal alloy
```

Write `/etc/alloy/config.alloy` with the same journal pipeline labels as
liberty-prime (`host`, `unit`, `identifier`, `level`), `host = "hermes"`, and
the Loki write endpoint at `svc:loki`:

```alloy
loki.relabel "journal" {
  forward_to = []
  rule { source_labels = ["__journal__systemd_unit"]; target_label = "unit" }
  rule { source_labels = ["__journal_syslog_identifier"]; target_label = "identifier" }
  rule { source_labels = ["__journal_priority_keyword"]; target_label = "level" }
}

loki.write "liberty_prime" {
  endpoint { url = "https://loki.tail8255cc.ts.net/loki/api/v1/push" }
}

loki.source.journal "journal" {
  labels = { host = "hermes" }
  forward_to = [loki.write.liberty_prime.receiver]
  relabel_rules = loki.relabel.journal.rules
}
```

Pin Alloy's own UI/metrics port to loopback and disable reporting via
`CUSTOM_ARGS` in `/etc/default/alloy`:

```
CUSTOM_ARGS="--server.http.listen-addr=127.0.0.1:12345 --disable-reporting"
```

Start it and check the unit:

```bash
systemctl enable --now alloy
systemctl status alloy
```

## Step 3: Hermes OTLP export

Edit `/home/hermes/.hermes/config.yaml` so `monitoring.export.otlp` has
`enabled: true` and the endpoint below (metrics and logs derive from the
`/v1/traces` path):

```yaml
monitoring:
  gateway_health_export:
    enabled: true
  export:
    otlp:
      enabled: true
      endpoint: https://alloy.tail8255cc.ts.net/v1/traces
```

Install the optional extra as `hermes` — do not run it from the wrong Python:

```bash
sudo -u hermes -H bash -lc 'cd ~/.hermes/hermes-agent && PY=$(ls -d ~/.hermes/tools/python-*/bin/python3 | tail -1) && "$PY" -c "import pm; pm.sync_venv([\"otlp\"], explicit=True)"'
```

Restart the user gateway:

```bash
sudo -u hermes XDG_RUNTIME_DIR=/run/user/1000 \
  systemctl --user restart hermes-gateway.service
```

Confirm the endpoint is configured and the OTel SDK is installed:

```bash
sudo -u hermes -H bash -lc 'hermes monitoring status'
```

## Verification

On liberty-prime, after the first 60 s export interval:

```bash
curl -fsS --get --data-urlencode 'query=hermes_gateway_up' \
  http://127.0.0.1:9090/api/v1/query
curl -fsS --get --data-urlencode 'query=hermes_gateway_previous_exit' \
  http://127.0.0.1:9090/api/v1/query
curl -fsS --get --data-urlencode 'query=hermes_gateway_memory_pressure' \
  http://127.0.0.1:9090/api/v1/query
```

Loki returns hermes journal entries:

```bash
curl -fsS --get --data-urlencode 'query={host="hermes"}' \
  --data-urlencode 'limit=5' http://127.0.0.1:3100/loki/api/v1/query_range
```

Listener sweep on liberty-prime — the only non-loopback answers should be
`:22` and tailscaled's peerapi:

```bash
ss -ltnH | awk '{print $4}' | grep -vE '^(127\.0\.0\.1|\[::1\])'
```

On hermes, `node_exporter` must be on the Tailscale IP only, not `0.0.0.0`:

```bash
ss -ltnH | grep ':9100'
```

## Notes

- **No authentication on `svc:loki` or `svc:alloy`.** Any tailnet member can
  push logs or metrics.
- **The VM has no backup.** Loki keeps 14 days; size the journal push with
  that in mind.
- **Alloy keeps only the Hermes metrics.** Traces and OTLP logs are dropped at
  Alloy; the journal already carries the logs.
- **The node_exporter bind address is an IP.** If the VM is recreated and gets
  a new Tailscale address, rerun `tailscale ip -4` and update the `ARGS` line
  in `/etc/default/prometheus-node-exporter`. The Prometheus target itself uses
  MagicDNS and needs no change.
