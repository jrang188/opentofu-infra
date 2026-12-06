# hermes backup to Cloudflare R2

The `hermes-backup` bucket is created by `terraform/r2/`. Terraform's job stops
there: the backup client, schedule, and retention live on the hermes VM and are
set up by hand, like the rest of the host
([`hermes-vm-bootstrap.md`](hermes-vm-bootstrap.md),
[`hermes-observability.md`](hermes-observability.md)).

## Why restic

Plain files: restic writes ordinary encrypted objects to a bucket, and the
repository can be read back with any restic binary and the repository password.
No app-owned database, no vendor S3 API beyond PutObject/GetObject/DeleteObject.
Deduplicated and compressed, so repeated daily snapshots cost incrementally
rather than the size of the tree each time.

## Free tier budget

Measured on the VM on 2026-12-05, with the exclusion list below:

| Path | Size |
|---|---|
| `/home/hermes` total | ~21 GB |
| Inside it: `.cache`, `.npm`, `.local` | ~11 GB (reproducible, excluded) |
| `.hermes` toolchains: `bin`, `tools`, `venvs`, `installs`, `lazy-packages`, `hermes-agent`, `cache` | ~6 GB (re-downloadable, excluded) |
| **Curated backup set** (`.hermes` minus the above, `notes`, `work`, `.ssh`, `.config`) | **~4.6 GB raw** |

Free tier is 10 GB-month of Standard storage, 1M Class A and 10M Class B
requests per month. With restic dedupe and compression the first snapshot is
the expensive one and later snapshots add only changed chunks, so ~4.6 GB of
mostly-text source leaves room for a handful of retained snapshots. Growth past
10 GB starts billing at $0.015/GB-month — the exclusion list, not retention, is
what keeps this free. Class A operations are dominated by `UploadPart` and stay
orders of magnitude under 1M; `DeleteObject` and `AbortMultipartUpload` are free.

## Scope

`/home/hermes` only. That covers the vault (`notes/`), the repos under `work/`,
the agent's session store (`state.db`), and the host's own config files — but
**not** `/etc`, so a rebuild from this backup does not restore `/etc/restic/env`,
the timer, or the host preparation in
[`hermes-vm-bootstrap.md`](hermes-vm-bootstrap.md). Those are documented manual
steps; the backup set is deliberately the part that cannot be re-derived.

## One-time setup on the VM

1. Install restic (`apt install restic` on Ubuntu 24.04).
2. Retrieve the credentials for the `hermes-backup` bucket. They are the
   `r2-hermes-backup` item in the 1Password `Development` vault: Access Key ID
   in `username`, Secret Access Key in `credential`.
3. Create the restic password (a new 1Password item, `restic-hermes-backup`).
   This is the only key that can decrypt the repository — losing it makes the
   backup worthless, and it is deliberately not stored in R2.
4. Write `/etc/restic/env` (mode 0600, root-owned) with:

```sh
RESTIC_REPOSITORY=s3:https://<ACCOUNT_ID>.r2.cloudflarestorage.com/hermes-backup
RESTIC_PASSWORD=...
AWS_ACCESS_KEY_ID=...
AWS_SECRET_ACCESS_KEY=...
```

This file is the one accepted plaintext secret on the VM. A systemd timer cannot
run `op run`, so the honest choice is a root-only file on a tailnet-only host
rather than a backup that depends on a human signing in to 1Password. The
password is additionally kept in 1Password, which is what makes the file
recreatable after a rebuild.

## First snapshot and verify

```bash
set -a; . /etc/restic/env; set +a
restic init
restic backup /home/hermes \
  --exclude /home/hermes/.cache \
  --exclude /home/hermes/.npm \
  --exclude /home/hermes/.local \
  --exclude /home/hermes/.hermes/cache \
  --exclude /home/hermes/.hermes/bin \
  --exclude /home/hermes/.hermes/tools \
  --exclude /home/hermes/.hermes/venvs \
  --exclude /home/hermes/.hermes/installs \
  --exclude /home/hermes/.hermes/lazy-packages \
  --exclude /home/hermes/.hermes/hermes-agent \
  --exclude /home/hermes/.hermes/*/node_modules \
  --exclude '*.log'
restic snapshots
restic check --read-data-subset=5%
```

`.hermes/state.db` is the session/memory store and the single most valuable
file in the set; confirm it is in the snapshot (`restic ls latest | grep
state.db`) before trusting the backup.

## Schedule and retention

`restic backup` daily, `restic forget --keep-daily 7 --keep-weekly 4 --prune`
weekly. `prune` is the Class A-heavy step; weekly is deliberate. A systemd timer
or cron entry on the VM — not Terraform, which does not manage anything inside
the host.

Not automated yet: this runbook is the manual path, and it is what the
pre-migration state copy in the README is standing in for until it runs.
