# Personal Home Environment

Docker Compose configs for the home lab: two Raspberry Pis (and a Synology NAS around them) running everything from Home Assistant to media tooling behind Traefik.

## Clusters and deployment

This repo drives two separate Raspberry Pis (separate Docker daemons), named with the NATO phonetic alphabet, plus one Mac running a single container. The Pis reuse the same compose files; per-host differences come from each host's `.env`.

- **alpha** - the first Pi (`192.168.198.3`). Served on the root wildcard `*.pkarpovich.space` (no prefix). Deploys the full stack: `docker compose up -d` against `compose.yml`, which pulls every service in via its top-level `include:`.
- **bravo** - the second Pi / cluster (`192.168.199.72`). Served under `*.bravo.pkarpovich.space` via its own Traefik (longest-match wins over the root wildcard, no conflict). Deploys an explicit subset (no `compose.yml`): `docker compose -f compose-traefik.yml -f compose-updater.yml up -d`, i.e. Traefik + updater only.

- **mbp** - the Mac (colima), not a Pi and not part of the spot deploys. It runs exactly one container, the ralphex-farm execution runner, from `compose-ralphex-runner.yml` and its own `.env.mbp`, brought up by hand. Nothing on it is exposed: the runner only dials out to the farm on bravo. Its state lives under `$HOME/ralphex` and is outside the backup audit below - the clones and caches are disposable and its credentials are provisioned by hand.
- **lasso** - the DigitalOcean droplet in Frankfurt, behind its own Traefik ([traefik-docker-gateway](https://github.com/pkarpovich/traefik-docker-gateway)) and not part of the spot deploys either. It runs two things from here, both brought up by hand: the tailnet's private DERP relay from `compose-derp.yml`, and the GitHub webhook that triggers Gitea mirror syncs from `compose-mirror-hook.yml`. Its own tailscaled is the tailnet's peer relay, and the exit node on the same box comes from [vpn-exit-node](https://github.com/pkarpovich/vpn-exit-node). See [`docs/tailnet.md`](docs/tailnet.md) for why the relay exists and what the tailnet looks like.

So the *file set* per host is chosen by the deploy task (`include:` for alpha vs `-f` flags for bravo); the *values* per host come from `.env`. There are no `-bravo` duplicate compose files - `bravo`'s `.env` sets `ROOT_DOMAIN=bravo.pkarpovich.space`, so the shared `traefik/static/traefik.yml` issues the `*.bravo.pkarpovich.space` wildcard cert and the `updater.${ROOT_DOMAIN}` route resolves to the bravo zone with zero edits.

alpha and bravo deploy themselves: a timer on each host fast-forwards to `origin/main` within five minutes of a merge, runs the host's compose command and reports to Telegram - see [`autodeploy/README.md`](autodeploy/README.md). The file set per host comes from `DEPLOY_HOST` in `/etc/autodeploy/env`.

A manual deploy still works via [spot](https://github.com/umputun/spot), wrapped in [mise](https://mise.jdx.dev/) tasks:

```sh
mise run deploy-alpha   # full stack on the first Pi
mise run deploy-bravo   # traefik + updater on the second Pi
```

Secrets are never committed. Each host holds its own `.env` (git-ignored); alpha pulls some values from its on-host `stash` KV, while bravo has no KV so its `.env` is placed on the host manually. The repo ships `.env.bravo.example` as a non-secret template for the bravo host.

The shared Traefik HTTPS entrypoint sets `respondingTimeouts` (read/idle = 600s) so long requests through the proxy - notably Gitea container-registry image pushes - do not hit the default cutoffs. This applies to both clusters since `traefik/static/traefik.yml` is shared.

## Services

The compose files are the source of truth; this table is the map. Everything below runs on alpha unless noted.

| Compose file | Services | Exposed at |
|---|---|---|
| `compose.yml` | homepage, dozzle, iSponsorBlockTV | `home.*`, `logs.*` |
| `compose-traefik.yml` | traefik (alpha + bravo) | `traefik.*` |
| `compose-updater.yml` | updater (alpha + bravo) | `updater.*` |
| `compose-grafana.yml` | grafana, prometheus, loki, tempo, otel-collector, mcp-grafana, whoami | `grafana.*`, `prometheus.*`, `mcp-grafana.*` |
| `compose-homeassistant.yml` | homeassistant, matter-server | `homeassistant.*` |
| `compose-gatus.yml` | gatus (uptime + heartbeat monitoring, telegram alerts) | `ping.*` |
| `compose-media.yml` | tautulli | `tautulli.*` |
| `compose-jackett.yml` | jackett, flaresolverr (stateless CF solver, also used by scripts on both hosts) | `jackett.*`, `flaresolverr.*` |
| `compose-linkding.yml` | linkding (bookmarks) | `bookmarks.*` |
| `compose-ryot.yml` | ryot + postgres (media/fitness tracker) | `ryot.*` |
| `compose-deploy.yml` | stash (KV for secrets; audit log on, see `/audit` as admin) | `stash.*` |
| `compose-gitea.yml` | gitea (git hosting, container registry, Actions control plane; the runner is on mbp) | `git.*`, ssh on `:4022` |
| `compose-nats.yml` | nats (JetStream; the message bus for tuclaw on bravo, turtle-hub, magnet-feed-sync and the Mac-side scripts - moved here from turtle-hub on 2026-09-14) | `:4222` on the LAN, no HTTP route |
| `compose-seaweedfs.yml` | seaweedfs (S3 for tuclaw voice messages, generated images and turtle-hub artifacts - moved here from turtle-hub on 2026-09-14; services get STS role sessions for Authelia tokens, everything else still talks to it as `anonymous`, see [Authentication](#authentication)) | `s3-hub.*`, `:8333` on the LAN |
| `compose-slowreader.yml` | slowreader (local-first RSS reader, built from a pinned upstream commit, behind Authelia; see the file header) | `slowreader.*` |
| `compose-bookorbit.yml` | bookorbit + pgvector postgres + the read-aloud worker (ebook and audiobook library with KOReader and iPhone sync; its library is `/volume2/media/bookorbit` on the NAS, separate from the Calibre library and the Plex audiobooks; see the file header) | `bookorbit.*` |
| `compose-victoriametrics.yml` | victoriametrics (long-term store for the flat's own sensors, see [Home climate](#home-climate)) | internal only |
| `compose-authelia.yml` | authelia (SSO portal + the `authelia@docker` forward-auth middleware, see [Authentication](#authentication)) | `auth.*` |
| `compose-torrents.yml`, `compose-twitch.yml` | qbittorrent + flood, ganymede - standalone `-f` deploys, not in the alpha `include:` set | |
| `compose-derp.yml` | private Tailscale DERP relay - **lasso only**, by hand: `docker compose -f compose-derp.yml up -d --build` (see [`docs/tailnet.md`](docs/tailnet.md)) | `derp.pkarpovich.dev`, STUN `3478/udp` |
| `compose-mirror-hook.yml` | GitHub push webhook that triggers the Gitea mirror sync - **lasso only**, by hand: `docker compose -f compose-mirror-hook.yml up -d --build` (see [`docs/alpha-host.md`](docs/alpha-host.md#mirror-latency)) | `hooks.pkarpovich.dev` |
| `compose-ralphex-runner.yml` | ralphex-farm execution runner - **mbp only**, by hand: `docker compose -p runners --env-file .env.mbp -f compose-ralphex-runner.yml pull && ... up -d` | not exposed (outbound only) |

Adjacent but not in this repo: Plex lives on the Synology NAS (Gitea did too until 2026-09-13, when the NAS CPU - a 4-vCPU VM, tailscaled and torrents on a J4125 - made 45 MB of SQLite answer in 14 s); tuclaw and the ralphex-farm control plane live on bravo in their own repos. Only the farm's execution runner, which runs on mbp, is deployed from here - the farm repo ships a `docker-compose.runner.yml` of its own, but that one is reference documentation and deploys nothing.

Not everything here is a container. [`subnet-relay/`](subnet-relay/README.md) is a small systemd service on **bravo** that lets Home Assistant (on alpha) reach the Xiaomi devices and the Samsung TV sitting on the WiFi subnet - they only answer requests coming from their own subnet. Read it before adding such a device or when one changes its IP.

## Conventions

- **New service** = its own `compose-<name>.yml` + an entry in `compose.yml`'s `include:` list (or service block in an existing themed file). Traefik exposure via labels: `Host(\`<sub>.${ROOT_DOMAIN}\`)` + `entrypoints=https` + `tls.certresolver=le`. Wildcard DNS resolves any new subdomain to alpha automatically.
- **Healthchecks are expensive on a Pi**: steady-state interval 5m minimum (a 10s default across a dozen containers once cost a third of the CPU). For containers whose Traefik routing waits on `health: starting`, add `start_period` + `start_interval` so the router appears seconds after boot, not minutes.
- **Backup coverage moves with the change**: anything that creates persistent state on alpha or bravo must land in `backup/hosts/<host>/includes.txt` (or a dump hook in `pre-backup.sh` for databases, or `audit-ignore.txt` with a reason) in the same PR. A weekly audit diffs live volumes/projects/db-containers against these lists and reports drift to telegram.
- **Mount config directories, never single files**: `git pull` replaces a changed file with a new inode, and a container that bind-mounts the file itself keeps reading the old one until it is recreated - `docker compose up -d` does not notice, since the compose file did not change. Every service config lives in its own directory (`.config/<service>/`, `gatus/`, `traefik/static/`, `traefik/dynamic/<host>/`) and the directory is what gets mounted.
- **Grafana is provisioned from the repo**: datasources, dashboards and alerting live in `grafana/` and are read-only in the Grafana UI. To change a dashboard, edit it in the UI, copy the JSON model ("Export" > "Export as JSON", external sharing off) over `grafana/dashboards/<uid>.json` and open a PR; Grafana reloads the directory within 30 seconds of the deploy. A dashboard deleted from the directory disappears from Grafana.
- **Hand-written Home Assistant config lives in `homeassistant/packages/`**, mounted read-only into `/config/packages`: template sensors, integration blocks, and every automation and script. They are read-only in the HA UI, so a change is a YAML edit and a PR. Everything Home Assistant writes itself (`.storage`, the database, `secrets.yaml`) stays in the host-only `volumes/homeassistant/` and is covered by the restic backup; `automations.yaml` and `scripts.yaml` there stay empty, and anything created in the UI editor lands in them until it is moved into a package.
- **Putting a service behind SSO** = one router label, `middlewares=authelia@docker`, after listing every non-browser caller of that host. See [Authentication](#authentication).

## Authentication

[Authelia](https://www.authelia.com/) at `auth.*` is the single sign-on portal for the whole estate: one account (`pkarpovich`), passkey login with the passkey kept in 1Password, and a Traefik `forwardAuth` middleware named `authelia` that any router opts into with one label. It runs on alpha only. The session cookie is set on the root domain, so a `*.bravo.*` route could reuse the same session later by pointing a bravo-side middleware at alpha; nothing on bravo is wired today, on purpose.

The default policy is `one_factor`, which a passkey login satisfies on its own; the account password exists for the first sign-in and as the fallback. `info.*` carries the single `two_factor` rule, and that rule is load-bearing: Authelia hides the whole second-factor UI, WebAuthn credential registration included, until at least one policy requires `two_factor`, so without it a passkey could never be registered. The canary therefore asks for one more WebAuthn tap after sign-in; everything else is one tap. Sessions live in `authelia-redis` (AOF-persisted, reachable only over the internal `authelia` network), so restarts and deploys keep you signed in for the `remember_me` window. Persistent state (SQLite + the one-time-code file) is the `authelia` volume, listed in the alpha backup includes; the Redis volume holds sessions only and is audit-ignored, a re-login rebuilds it.

Protecting a service is `traefik.http.routers.<router>.middlewares=authelia@docker`. Before adding it, list every non-browser caller of that host - Gatus targets, Homepage widgets, tokens handed out through tuclaw's secret broker, CI webhooks - and either give them a `bypass` rule with `resources:` in `authelia/configuration.yml` or leave the service alone. `info.*` (whoami) is the canary: it is protected and echoes `remote-user` once you are signed in. `traefik.*` is deliberately still open: the Homepage Traefik widget fetches it through the public URL.

### OpenID Connect clients

The login page wears the turtle gate guard: `authelia/assets/` is the `server.asset_path` with `logo.png` (shown at 64 px above the form), `favicon.ico` (the helmet alone, 16-64 px) and `locales/en/portal.json`, which overrides six portal strings. The vector sources are in `authelia/branding/`; render PNG and ICO from them. Authelia gives no stability guarantee for locale keys, so before an upgrade check that every key in `portal.json` still exists in the release's `internal/server/locales/en/portal.json`; a renamed key silently falls back to the stock text.

SeaweedFS trusts Authelia too. `seaweedfs/iam.json` names Authelia as an OIDC provider for the audience `https://seaweedfs-s3`. A service exchanges its `client_credentials` token for a temporary S3 session through STS `AssumeRoleWithWebIdentity`, against a role whose trust policy pins `oidc:sub` to the service's client id (`hub-heap` -> role `heap`, bucket `heap` only). `seaweedfs/s3.json` holds only the `anonymous` identity, whose actions every request without credentials gets. Loading either file switches enforcement on for every request, so both always ship together, and a bucket is closed by taking it out of the anonymous actions. Static keys for clients that cannot get a token (the Obsidian plugin, Claude Code sessions on the Macs) are identities in `s3.json` whose keys are `${VAR}` references filled from `.env` (`OBSIDIAN_PLUGIN_*`, `OBSIDIAN_SESSIONS_*`); SeaweedFS drops a credential whose variable is unset. Their permissions come from `policyNames`, never from legacy `actions`: `Write:<bucket>` also allows DeleteObject, while the IAM policy `obsidian-put` (`s3:PutObject` on `obsidian/*`) allows the upload and nothing else. tuclaw writes there through STS as role `obsidian-writer` (trust `oidc:sub` = `tuclaw`). The voice puck (`tuclaw-voice-esp32`) uploads a short clip of the room audio before every wake word trigger into `wakeword-captures`, the training set of its wake word model: identity `wakeword-puck` (`WAKEWORD_PUCK_*`) has policy `wakeword-put` (`s3:PutObject` on `wakeword-captures/*`), so a key read out of the puck's flash can only add objects, and the training script on the Mac reads the clips as `wakeword-training` (`WAKEWORD_TRAINING_*`, policy `wakeword-read`: `s3:GetObject` plus `s3:ListBucket` on that bucket only). The clips are recordings of the home, so the bucket is not in the anonymous actions. The STS signing key is `SEAWEEDFS_FILER_SIGNING_KEY` in `.env` (`openssl rand -base64 32`): SeaweedFS does not generate one. STS is young code, so read the IAM/STS part of the release notes on every bump.

Services that speak OIDC (Gitea, Grafana, Linkding, Ryot, ...) get SSO through Authelia's OIDC provider instead of forward-auth, so their own machine traffic - git over HTTPS, container registry pushes, API tokens, CI runners - is untouched and only the browser login changes. The provider's RSA key lives in `authelia/secrets/oidc.pem` and each client's hashed secret in `authelia/secrets/<client>.client_secret`; the directory is git-ignored and read through the `secret` template function. The HMAC secret is `AUTHELIA_IDENTITY_PROVIDERS_OIDC_HMAC_SECRET` in `.env`. Discovery URL: `https://auth.<domain>/.well-known/openid-configuration`.

Adding a client: `docker run --rm ghcr.io/authelia/authelia:4.39 authelia crypto hash generate pbkdf2 --random --random.length 64 --random.charset alphanumeric --no-confirm` prints a password and a digest - the digest goes to `authelia/secrets/<client>.client_secret` on alpha, the password into the application; add a `clients:` entry in `authelia/configuration.yml` with the application's callback as `redirect_uris`, then `docker compose restart authelia`. Consent is `implicit` (single user, own applications).

Machine clients (turtle-hub services calling eventkit-bridge and, later, each other) use the `client_credentials` grant with `private_key_jwt` and never have a client secret. Each service's RSA key is generated on alpha under `/srv/turtle-hub/oauth/<service>/key.pem` (0400, owned by the container uid) and never leaves the host; its public key goes to `authelia/secrets/<client>.pub` and into the client's `jwks` through `{{ secret ... | mindent 14 "|" | msquote }}`, like `oidc.pem`. Authelia 4.39 demands a `client_secret` unless every endpoint auth method of the client is key-based, so `introspection_`, `revocation_` and `pushed_authorization_request_endpoint_auth_method` are `private_key_jwt` too. First client: `hub-reminders`.

A service that signs a user in itself is a confidential client too, with the `authorization_code` and `refresh_token` grants and the same `private_key_jwt` key in the same two places. PKCE is required and the client registers one exact redirect URI, the service's own callback. The browser never calls the token endpoint, so the client needs no CORS origin and no `public: true`: the service keeps the tokens and the browser gets a session cookie (RFC 10017, section 6.1). Put the public key in `authelia/secrets/<client>.pub` before the entry is merged: the autodeploy restarts Authelia on a change under `authelia/`, and Authelia does not start while a `secret` file is missing. First client: `hub-yotei`.

Home Assistant (alpha): no OIDC in core, so sign-in goes through the [hass-oidc-auth](https://github.com/christiaangoossens/hass-oidc-auth) custom component, installed by hand into `volumes/homeassistant/custom_components/auth_oidc` from the release zip, not from the git tag: the zip carries the compiled `static/style.css`, without which the sign-in page renders unstyled (no HACS here, updates are manual too) and configured in `homeassistant/packages/auth_oidc.yaml`. Authelia client `home-assistant` is public with PKCE; the plugin reads the user from userinfo, so no claims policy is needed. `force_https` is required because Traefik reaches HA over http. The existing HA user was linked by username on the first sign-in through `automatic_user_linking`, which is off again: it would hand any Authelia user with a matching name that HA account, MFA included. Existing links keep working. Long-lived access tokens (Gatus, MCP, automations) are not affected. The local login stays as the fallback at `/?skip_oidc_redirect=true`; the companion apps sign in with a device code shown in the app.

Grafana (alpha, `compose-grafana.yml`): client id `grafana`, callback `https://grafana.<domain>/login/generic_oauth`, PKCE required, and a `claims_policies.grafana` entry that puts `email`/`name`/`groups`/`preferred_username` into the ID token because Grafana's generic OAuth reads them from there. Grafana side is all environment (`GF_AUTH_GENERIC_OAUTH_*`, plaintext secret as `GRAFANA_OAUTH_CLIENT_SECRET` in `.env`); the login binds to the existing local user by **email** (`GF_AUTH_OAUTH_ALLOW_INSECURE_EMAIL_LOOKUP=true` - Grafana's OAuth user sync matches only by `auth_id` or, with that flag, by email, never by login; "insecure" means trusting the IdP's email claim, which is fine when the IdP is our own Authelia), so the local user's email must equal the Authelia account's; the `admins` group maps to `GrafanaAdmin`, anything else to `Viewer`. The local admin credentials come from `GRAFANA_USER`/`GRAFANA_PASSWORD` in `.env` (shared with the Homepage widget) and stay as the fallback; the Homepage widget, `mcp-grafana` (service-account token) and the Gatus check are untouched because nothing sits in front of the host.

Linkding (alpha, `compose-linkding.yml`, 1.46): client id `linkding`, callback `https://bookmarks.<domain>/oidc/callback/`, PKCE on (linkding's default), `client_secret_post`. Linkding uses the stock mozilla-django-oidc backend, which matches an existing account by its **email** field and otherwise creates a user named after the claim, so the local superuser's email must equal the Authelia account's before the first OIDC sign-in. Plaintext secret as `LINKDING_OIDC_CLIENT_SECRET` in `.env`; the API tokens (browser extension, tuclaw's secret broker) are untouched.

Ryot (alpha, `compose-ryot.yml`, v10): client id `ryot`, callback `https://ryot.<domain>/api/auth`, scopes `openid email`, no PKCE, and a `claims_policies.ryot` entry putting `email` into the ID token - Ryot reads it from there, not from userinfo, and fails with "Email not found in OIDC token claims" otherwise. Ryot matches an OIDC login **only** by the `sub` stored in `user.oidc_issuer_id` and otherwise creates a new user named after the email - it never links by email or name - so the existing local user is pre-linked by hand: `UPDATE "user" SET oidc_issuer_id = '<sub>'` in `ryot-db`, where `<sub>` comes from `docker exec authelia authelia storage user identifiers export --config /config/configuration.yml --file /tmp/ids.yml` (one identifier per user, shared by all clients). Plaintext secret as `RYOT_OIDC_CLIENT_SECRET` in `.env`; `FRONTEND_URL` is required for the callback. Local login stays (no `USERS_DISABLE_LOCAL_AUTH`).

BookOrbit (alpha, `compose-bookorbit.yml`): client id `bookorbit`, callbacks `https://bookorbit.<domain>/oauth2-callback` for the web and `bookorbit://oauth2-callback` for the iPhone app, PKCE required, `client_secret_post`. The provider is configured in the BookOrbit UI (Settings -> OIDC), not in the environment: issuer `https://auth.<domain>`, the plaintext secret from `BOOKORBIT_OIDC_CLIENT_SECRET` in `.env`, which compose does not read. The first admin is created at `/auth/setup` with the `x-setup-token` header set to `BOOKORBIT_SETUP_TOKEN`.

Gitea (on the NAS, proxied at `git.*`): client id `gitea`, callback `https://git.<domain>/user/oauth2/authelia/callback` - the `authelia` path segment is the Authentication Source name, so the two must match. In Gitea: Site Administration -> Identity & Access -> Authentication Sources -> Add: type OAuth2, name `authelia`, provider OpenID Connect, client id/secret from above, auto discovery URL as above. Sign in via the new button once and Gitea offers to link the existing account with its password; no `app.ini` change (no auto-registration wanted, single user).

### Bootstrap (once, on alpha)

1. Three secrets into `.env`, `AUTHELIA_SESSION_SECRET`, `AUTHELIA_STORAGE_ENCRYPTION_KEY` and `AUTHELIA_IDENTITY_PROVIDERS_OIDC_HMAC_SECRET`, each from `docker run --rm ghcr.io/authelia/authelia:4.39 authelia crypto rand --length 64 --charset alphanumeric`; the OIDC signing key from `docker run --rm -v ./authelia/secrets:/keys ghcr.io/authelia/authelia:4.39 authelia crypto pair rsa generate --bits 4096 --directory /keys --file.private-key oidc.pem --file.public-key oidc.pub`.
2. `cp authelia/users_database.example.yml authelia/users_database.yml` (git-ignored - the repo is public), set the email, and paste the `Digest` line from `docker run --rm ghcr.io/authelia/authelia:4.39 authelia crypto hash generate argon2 --random --random.length 32 --no-confirm` as `password`. Keep the printed password in 1Password.
3. `docker compose up -d authelia whoami`.
4. Sign in at `auth.*` with the password, open `https://auth.<domain>/settings/two-factor-authentication` (user menu -> Settings -> Two-Factor Authentication) and Add a WebAuthn credential. The one-time code it asks for is in `docker exec authelia cat /data/notification.txt`. Save the passkey to 1Password.
5. From now on use the passkey button on the login page. `info.*` should answer with `remote-user: pkarpovich`.

## Backups

Nightly restic snapshots from both Pis to an append-only rest-server on the Synology, offsite mirror + encrypted media archive to DigitalOcean Spaces, monthly retention prune, Gatus heartbeats end to end. Full design, schedules, and the restore runbook: [`backup/README.md`](backup/README.md).

## Home climate

The flat's own sensors live in VictoriaMetrics (`compose-victoriametrics.yml`): temperature, humidity and pressure from the three Eve Weather units, the four Eve Thermo radiator valves (temperature, target, mode, valve opening), and the Xiaomi purifier and fan. Home Assistant is the only collector - its `prometheus:` block in `homeassistant/packages/monitoring.yaml` picks the entities, and VictoriaMetrics scrapes `/api/prometheus` once a minute with a dedicated long-lived token, `HA_PROMETHEUS_TOKEN` in `.env`. Retention is 100 years and separate from Prometheus. The room history back to July 2024 was imported from InfluxDB when it was retired on 2026-09-27; "Living room" and "Living_room" were merged into the Eve Weather LR series on the way.

Outdoor weather is not stored at all. The Grafana dashboard "Home Climate" reads it live through the Infinity plugin: the Open-Meteo forecast (2 days back, 16 ahead) and its ERA5 archive for history, plus the current reading of the IMGW Łódź station. The flat's coordinates are not in the dashboards: the Infinity datasource appends `latitude`/`longitude` to every request from `OPENMETEO_LATITUDE`/`OPENMETEO_LONGITUDE` in `.env`, so the dashboard URLs carry only the other parameters. That is why the dashboard's default range reaches into the future; the room and history panels carry their own relative ranges.

## Monitoring

Gatus at `ping.*` watches the estate: HTTP/ICMP/DNS/TCP endpoints plus external heartbeats for anything that runs on a schedule (restic on both hosts, the offsite job, Time Machine). Every one of those is a liveness check, so none of them notices a host that is alive but can no longer write to disk - the failure that took alpha down for five hours unseen on 2026-09-09. A per-host timer closes that gap by writing a probe file every five minutes and pushing the outcome to its own heartbeat endpoint: [`watchdog/README.md`](watchdog/README.md).

After a power cut alpha usually boots before the NAS, and the NFS automount and the containers that live on the share stay down until someone notices. A timer on alpha remounts the share once the NAS answers and starts those containers again: [`nas-recover/README.md`](nas-recover/README.md).

## Setup

Deployment is covered in [Clusters and deployment](#clusters-and-deployment) above. In short:

1. Clone this repository onto the target Pi (the `git checkout` step in `spot.yml` does this automatically on first deploy).
2. Place the host's `.env` (git-ignored) with that host's values - never edit the compose files. Use `.env.bravo.example` as a template for a bravo-style host. On alpha also place `authelia/users_database.yml` (git-ignored, see [Authentication](#authentication)).
3. Deploy with `mise run deploy-alpha` or `mise run deploy-bravo`.

Everything alpha runs outside compose, and the order a from-scratch rebuild has to follow, is in [`docs/alpha-host.md`](docs/alpha-host.md).

## License

This project is open source, under the terms of the [MIT license](/LICENSE).
