# Backups: restic -> Synology NAS

Nightly encrypted backups of alpha and bravo to the Synology NAS (192.168.198.2) over the restic REST protocol.

## Architecture

- **rest-server** runs on the NAS (Container Manager, `restic/rest-server`, data in `/volume2/restic_backups`) with `--append-only --private-repos`: each host authenticates as its own user (`alpha`, `bravo`), sees only its own repository, and cannot delete or overwrite existing snapshots - a compromised host cannot destroy its history.
- **Each Pi** runs a systemd timer (`restic-backup.timer`) that executes `backup.sh`: pre-backup hook (database dumps) -> `restic backup` with the host's include/exclude lists -> success push to Gatus. A dump that fails does not stop the run: on alpha every dump is a step of its own, the other dumps and `restic backup` still run (with the previous night's copy of the failed dump), and the run is reported failed. Before 2026-12-14 one failed dump cancelled the whole backup, which is how alpha went without one from 2026-12-10 to 2026-12-14 when VictoriaMetrics v1.158 started refusing GET on its snapshot API.
- **Two secrets per host**, both outside git in `/etc/restic/`:
  - transport password (HTTP auth to rest-server, embedded in `RESTIC_REPOSITORY`)
  - repository encryption password (`/etc/restic/repo-pass`, generated on the host; keep a copy in the password manager - without it backups are unrecoverable)

## Schedule

| Host | Backup | Repo check | Why this slot |
|---|---|---|---|
| bravo | 02:30 | Sun 03:15 | before tuclaw dreaming (04:00) |
| alpha | 03:30 | Sun 05:30 | quiet hours, before turtle story (08:00) |

Retention policy (applied by the NAS prune task, see below): `--keep-daily 7 --keep-weekly 4 --keep-monthly 6`.

## Consistency

- Postgres (turtle-hub x4): `pg_dumpall | gzip` into `/var/backups/restic-dumps` before every run; raw pg volumes are deliberately NOT in the include list.
- SQLite (tuclaw.db, turtle-hub `.db/*.db`, magnet-feed-sync): `sqlite3 .backup` online copy into the dump dir; live files are additionally included raw where their directory is backed up.
- seaweedfs (1.2G, voice messages + generated images + turtle-hub artifacts; in the home-environment stack since 2026-09-14): backed up live; volumes are append-only logs, crash-consistent copy is acceptable.
- VictoriaMetrics (home sensors, a few MB): the whole volume is included, and `pre-backup.sh` recreates a snapshot first, so a consistent copy sits under `data/{big,small,indexdb}/snapshots/<name>` next to the live parts. On restore, if the live parts refuse to start, move the snapshot directories into place of the live ones.
- Home Assistant: raw config dir (`volumes/homeassistant`), community-standard restore path.

## Install / update on a host

```
cd ~/home-environment && git pull
sudo ./backup/install.sh alpha   # or bravo
```

First install only: edit `/etc/restic/env` - replace `TRANSPORT_PASSWORD` with the host's rest-server password and `GATUS_TOKEN` with the endpoint token. Then run once manually:

```
sudo systemctl start restic-backup.service && journalctl -u restic-backup -f
```

`install.sh` is idempotent: re-running refreshes units and the `/usr/local/bin/restic-backup` symlink, never touches existing secrets.

## Monitoring

Gatus external endpoints (`Backups / restic-alpha`, `Backups / restic-bravo`), same pattern as the Time Machine heartbeats: every run pushes `success=true|false` to the Gatus API (instant telegram alert on failure), and the 26h `heartbeat.interval` fires when a backup silently never runs. Tokens: `RESTIC_ALPHA_TOKEN` / `RESTIC_BRAVO_TOKEN` in alpha's `.env` (gatus container) and `GATUS_TOKEN` in each host's `/etc/restic/env`.

## Coverage audit (weekly)

`audit.sh` runs after the Sunday `restic check` (ExecStartPost) and compares live host state against the coverage lists: every named docker volume, every compose project dir, and every running postgres/mysql container must be matched by `includes.txt`, `excludes.txt`, a dump hook in `pre-backup.sh`, or an explicit line in `audit-ignore.txt` (with a `# reason`). Anything unmatched goes to telegram via [tg-relay-bot](https://github.com/pkarpovich/tg-relay-bot) (`RELAY_SECRET` in `/etc/restic/env`, URL defaults to `https://relay.pkarpovich.space/send`) - no bot token ever lands on the hosts. The same verdict is pushed to a Gatus external endpoint (`Backups / backup-audit-alpha`, `backup-audit-bravo`, tokens `AUDIT_ALPHA_TOKEN` / `AUDIT_BRAVO_TOKEN` in alpha's `.env` and `GATUS_AUDIT_TOKEN` in each host's `/etc/restic/env`), so drift is a red tile on the dashboard until it is answered rather than one telegram message that scrolls away - which is exactly how the 2026-09-06 report went unfixed until alpha's card died three days later. The 8d `heartbeat.interval` also catches the audit silently not running at all. **The rule: any change that creates persistent state on a host must update these lists in the same PR** - the audit is the safety net for the forgotten case, not a substitute for doing it.

## Retention prune (on the NAS)

Append-only means the Pis cannot prune. A monthly DSM Task Scheduler job (root) does it locally:

```
docker run --rm -v /volume2/restic_backups:/repos \
  -e RESTIC_PASSWORD_FILE=/repos/.secrets/alpha.pass \
  restic/restic -r /repos/alpha forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
docker run --rm -v /volume2/restic_backups:/repos \
  -e RESTIC_PASSWORD_FILE=/repos/.secrets/bravo.pass \
  restic/restic -r /repos/bravo forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
```

`/volume2/restic_backups/.secrets/` holds copies of the two repo passwords (chmod 700; not reachable through the REST API thanks to `--private-repos`). Trade-off: someone with root on the NAS can read the backups - acceptable, the NAS already holds most of the source data.

## Restore

```
sudo -s; . /etc/restic/env; export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE
restic snapshots
restic restore latest --target /tmp/restore-test --include /home/tuclaw/tuclaw/data/tuclaw.db
```

Quarterly drill: restore one real file per host and open it. Yearly: `restic check --read-data-subset=5%`.

## Phase 2: offsite to DigitalOcean Spaces (fra1)

Nightly DSM Task Scheduler job `restic-offsite` (root, 05:30) runs `/volume2/restic_backups/offsite/offsite.sh`:

1. restic backup of Gitea into the local repo `/volume2/restic_backups/nas` - retired on 2026-09-13 when Gitea moved to alpha (the job step is removed there; the repo keeps its history). Gitea is now in alpha's nightly run: `/srv/gitea` minus `gitea/packages` (46G of rebuildable container-registry blobs, same policy as before), with `gitea.db` taken through the SQLite `.backup` hook.
2. `rclone sync` of the whole share (minus `.secrets/`, `bin/`, `offsite/`) to the standard bucket `pkarpovich-restic-mirror`. The mirror is a byte-copy of the restic repos - restorable from any machine with `restic -r s3:... restore`, no Synology needed. `--backup-dir` keeps overwritten/deleted objects under `versions/YYYYMMDD/` for 90 days (Spaces has no bucket versioning).
3. `rclone copy` (never sync - local deletions do not propagate) of `/volume2/media/me` through the `media-crypt` rclone crypt remote into the cold bucket `pkarpovich-media-archive` ($0.007/GiB/mo). Client-side encryption incl. filenames; crypt keys in 1Password item "rclone crypt media" - without them the offsite media copy is undecryptable.
4. Success/failure push to the Gatus external endpoint `Backups/restic-offsite` (26h heartbeat).

Static `rclone` + `restic` binaries live in `/volume2/restic_backups/bin/` (no docker dependency). All credentials in `/volume2/restic_backups/.secrets/` (0600): `spaces.env` (DO keys), `rclone.conf`, `crypt.pass`/`crypt.salt`, `nas.pass`, `offsite.env` (gatus token). DO Spaces scoped keys deny HeadBucket, hence `no_check_bucket = true` in rclone.conf.

## Adding coverage for new state

Any change that creates persistent state on a host updates coverage in the same change:

- A new compose project or bind-mounted data dir: add the path to `hosts/<host>/includes.txt`.
- A new named docker volume with state: add `/var/lib/docker/volumes/<name>` to the same file.
- A new postgres or mysql container: add it to `hosts/<host>/pre-backup.sh` (pg_dumpall, `POSTGRES_USER` read via `docker exec printenv`) and do not include the raw data volume.
- A sqlite file under active writes: add a `sqlite3 .backup` line to `pre-backup.sh`.
- Deliberately not backed up (caches, rebuildable data, metrics): add it to `hosts/<host>/audit-ignore.txt` with the reason as a comment, or the weekly audit reports it every Sunday.
- Deploy with `git pull` on the host and `sudo ./backup/install.sh <host>`. A new service on the NAS extends `offsite.sh` instead.
- A decommissioned service moves from includes to audit-ignore. Its data stays in old snapshots for the retention window.

## Gotchas

- DO scoped Spaces keys deny HeadBucket, so `no_check_bucket = true` stays in `rclone.conf`.
- The seaweedfs volume shows preallocation in `du` (about 21G) while the data is about 1G, so small snapshots of it are correct.
- Recreating Gatus wipes external-endpoint history. Re-push a success from each host afterwards.
- rest-server is append-only. Forget and prune run only from the NAS task, never from a client.
- The Gatus push host is `ping.pkarpovich.space`, not `gatus.*`.
- The DO bucket size in the dashboard includes in-flight multipart parts. Killing an uploading rclone aborts its session and the number drops, committed objects stay. Stale sessions: `rclone backend list-multipart-uploads`, then `rclone backend cleanup`.
- Single files over 50 GB: default rclone settings spiral on session breaks (restart plus backoff down to about 0.4 MB/s on a 30 MB/s link). Use `--s3-chunk-size 64M --s3-upload-concurrency 8` and a `--log-file`.
- busybox `pgrep` on the NAS, and killing root-owned processes as the ssh user, fail silently. Use `ps aux | grep`, and run root operations through `sudo -S` with the DSM admin password from the password manager. Docker is `/usr/local/bin/docker`, the ACL tool is `/usr/syno/bin/synoacltool`.
- DSM Task Scheduler "skipped: task is already running" means the previous run's process tree is still alive. `offsite.sh` has a flock guard, the tree may still need a root kill.

## Containers on the NAS

- DSM docker does not create bind-mount directories. Create them first.
- Images with a fixed uid: a compose `user:` override skips the entrypoint's root phase (ownership repair of `/data` and the image's own dirs) and breaks it. Read the entrypoint first (`docker inspect --format '{{.Config.Entrypoint}}'`, then `docker run --rm --entrypoint cat IMAGE <entrypoint path>`) and prefer `PUID`/`PGID` when the image supports them. tofa runs as PUID 1026, PGID 100, and rejects PUID 0 because of its embedded postgres.
- The media share ACL (`synoacltool -get /volume2/media`) allows only `group:administrators` (gid 101) and `user:PlexMediaServer`. POSIX bits are cosmetic while the ACL is active, even for the owner. A container that needs media gets `group_add: ["101"]`, and an entrypoint that drops privileges with setpriv must carry supplementary groups through (tofa does). Hardware transcode needs `/dev/dri`, render group gid 937, so `group_add: ["937"]`.
