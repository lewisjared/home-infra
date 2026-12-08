# Secrets migration: SOPS to External Secrets

This repository is public, so SOPS ciphertext in git history can be harvested now and decrypted later.
The PGP key behind it is not post-quantum.
Every secret that moves to External Secrets Operator (ESO) is therefore rotated as it moves.
Moving a value without rotating it protects nothing, because the old ciphertext stays in history for good.

This document inventories the 51 files with a top-level `sops:` block and orders their migration.
It names key names only.
Values are never read, printed or committed.

## Rules for every move

1. Issue the replacement credential at the provider first (the "manual rotation step" column).
2. Put the new value in the Bitwarden Secrets Manager project of the secret's store.
3. Add an `ExternalSecret` that writes a Secret with a new name, with the same type and key names.
4. Switch the consumer to the new name and confirm it works.
5. Revoke the old credential at the provider.
6. Delete the SOPS file and its `kustomization.yaml` entry.

A new Secret name avoids Flux pruning a Secret that ESO also owns.
Removing a SOPS file does not invalidate an old credential, so step 5 is the step that matters.

## Stores

One `ClusterSecretStore` per Bitwarden project, defined in `apps/production/security/external-secrets/cluster-secret-stores.yaml`.
Each is restricted with `spec.conditions[].namespaces`.
The Bitwarden project grant is the real boundary.
Any `ExternalSecret` in an allowed namespace can read any item the store's machine account can see.
The namespace list is what keeps a compromised app namespace away from platform credentials.

The plan proposed five tiers.
This inventory adds two, because two groups of secrets cross the proposed tiers:

- `cluster-backup` holds Kopia repository credentials.
  Five application namespaces each need them, and putting those namespaces in `cluster-data` would expose database credentials to them.
- `cluster-db-roles` holds database role passwords.
  They are needed both in `database` and in the namespace of each consuming app.
  A dedicated store avoids giving the apps the Barman and monitoring credentials in `cluster-data`.

| Store                        | Namespaces                                                                                                               | Holds                                                         |
| ---------------------------- | ------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------- |
| `bitwarden-cluster-platform` | cert-manager, flux-system, external-dns, cloudflared, tailscale, rook-ceph, democratic-csi, seaweedfs, authelia          | DNS and ACME tokens, tunnels, storage backends, Authelia keys |
| `bitwarden-cluster-data`     | database, monitoring, vela-s3                                                                                            | Barman and s3proxy credentials, alerting and Grafana secrets  |
| `bitwarden-cluster-db-roles` | database, date-jar, hindsight, immich                                                                                    | Postgres role passwords                                       |
| `bitwarden-cluster-backup`   | authelia, hermes, hermes-build, home-assistant, media, unifi                                                             | Kopia repository credentials                                  |
| `bitwarden-cluster-apps`     | binderhub, careers-vic, date-jar, default, flux-system, github-runners, hindsight, homepage, immich, media, unifi, voice | Application and registry credentials                          |
| `bitwarden-hermes-ops`       | hermes                                                                                                                   | Hermes runtime credentials                                    |
| `bitwarden-hermes-build`     | hermes-build                                                                                                             | Hermes build credentials                                      |

`flux-system` is in both `cluster-platform` and `cluster-apps`.
Flux can already read everything in the cluster, so this widens nothing, and it keeps the vela and GitHub tokens out of the platform project.
`default` is in `cluster-apps` only for the Docker Hub pull secret.

Each store reads its machine account token from a bootstrap Secret `bitwarden-<tier>-auth` (key `token`) in `external-secrets`.
These are created by hand and never committed (see `docs/EXTERNAL-SECRETS.md`).

## Waves

Low-risk apps go first and the platform goes last, so a mistake in the process costs the least when it is least understood.

| Wave | Scope                            | Files | Gate to start                                                    |
| ---- | -------------------------------- | ----- | ---------------------------------------------------------------- |
| 0    | Cluster-wide ESO and stores (PR) | 0     | Owner supplies project IDs and bootstrap tokens                  |
| 1    | Hermes                           | 1     | Wave 0 healthy. Then retire `external-secrets-hermes` and canary |
| 2    | Low-risk apps                    | 9     | Wave 1 verified                                                  |
| 3    | Apps with provider credentials   | 9     | Wave 2 verified                                                  |
| 4    | Data                             | 15    | CNPG role behaviour confirmed                                    |
| 5    | Platform and Kopia               | 16    | Waves 1 to 4 verified, recovery drill done                       |
| 6    | Cert issuers and SOPS retirement | 1     | `bootstrap` split done (see Flux ordering)                       |

## Conventions

- Store names are `bitwarden-<tier>`, and each store reads its token from the Secret `bitwarden-<tier>-auth` in `external-secrets`, key `token`.
- Name ExternalSecret manifests `*externalsecret*.yaml` and store manifests `*secretstore*.yaml`, so CODEOWNERS patterns match them.
  Each wave follows this.
- The Bitwarden provider looks a secret up by name when `remoteRef.key` is not a UUID.
  This needs `projectID` on the store (every store here sets it) and names that are unique within the project.
  Two items with the same name in one project make the lookup fail.

## Inventory

### Wave 1: Hermes

| File (under `apps/production/`)  | Secret                 | Keys               | Consumer                 | Manual rotation step                                                              | Store      |
| -------------------------------- | ---------------------- | ------------------ | ------------------------ | --------------------------------------------------------------------------------- | ---------- |
| `apps/hermes/hermes-secret.yaml` | `hermes/hermes-secret` | `BWS_ACCESS_TOKEN` | hermes HelmRelease (env) | New machine account token for the Hermes runtime in Bitwarden, revoke the old one | hermes-ops |

### Wave 2: Low-risk apps

| File (under `apps/production/`)                  | Secret                           | Keys                                                                                                                   | Consumer                              | Manual rotation step                                                                                                                 | Store |
| ------------------------------------------------ | -------------------------------- | ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ | ----- |
| `apps/careers-vic/careers-vic-secret.sops.yaml`  | `careers-vic/careers-vic-secret` | `CLAUDE_CODE_OAUTH_TOKEN`                                                                                              | careers-vic HelmRelease               | Issue a new token with `claude setup-token`, revoke the old one                                                                      | apps  |
| `apps/voice/voice-secret.yaml`                   | `voice/voice-secret`             | `HASS_TOKEN`                                                                                                           | speech-to-phrase                      | New long-lived token in the Home Assistant profile, delete the old one                                                               | apps  |
| `apps/homepage/homepage-secret.yaml`             | `homepage/homepage-media-keys`   | HOMEPAGE_VAR_{JELLYFIN,JELLYSEERR,RADARR,SONARR,PROWLARR,BAZARR,SABNZBD}_KEY, HOMEPAGE_VAR_PROXMOX_{USERNAME,PASSWORD} | homepage Deployment                   | New Jellyfin, Jellyseerr and Bazarr keys in their UIs, new Proxmox password. Arr and SABnzbd keys share items with the media secrets | apps  |
| `apps/media/prowlarr/prowlarr-secret.yaml`       | `media/prowlarr-secret`          | `PROWLARR__AUTH__APIKEY`                                                                                               | prowlarr HelmRelease (env)            | None. Update the same item used by homepage, Radarr and Sonarr indexer links                                                         | apps  |
| `apps/media/radarr/radarr-secret.yaml`           | `media/radarr-secret`            | `RADARR__AUTH__APIKEY`                                                                                                 | radarr HelmRelease (env)              | None. Update Prowlarr and homepage consumers of the key                                                                              | apps  |
| `apps/media/sonarr/sonarr-secret.yaml`           | `media/sonarr-secret`            | `SONARR__AUTH__APIKEY`                                                                                                 | sonarr HelmRelease (env)              | None. Update Prowlarr and homepage consumers of the key                                                                              | apps  |
| `apps/media/sabnzbd/sabnzbd-secret.yaml`         | `media/sabnzbd-secret`           | `SABNZBD__API_KEY`, `SABNZBD__NZB_KEY`                                                                                 | sabnzbd HelmRelease (env)             | None. Update Radarr, Sonarr and homepage consumers of the key                                                                        | apps  |
| `apps/media/qbittorrent/qbittorrent-secret.yaml` | `media/qbittorrent-secret`       | `OPENVPN_USER`, `OPENVPN_PASSWORD`, `WIREGUARD_PRIVATE_KEY`                                                            | qbittorrent HelmRelease (VPN sidecar) | VPN provider console: new credentials and a new WireGuard key pair                                                                   | apps  |
| `apps/unifi/unifi-secret.yaml`                   | `unifi/unifi-secret`             | `MONGO_PASS`                                                                                                           | unifi HelmRelease                     | Change the MongoDB user password with mongosh before the new value syncs                                                             | apps  |

### Wave 3: Apps with provider credentials

| File (under `apps/production/`)                                 | Secret                                  | Keys                                                                    | Consumer                                                                    | Manual rotation step                                                                                                     | Store |
| --------------------------------------------------------------- | --------------------------------------- | ----------------------------------------------------------------------- | --------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ | ----- |
| `apps/github-runners/ghcr-token-refresher/ghcr-pat-secret.yaml` | `github-runners/ghcr-pat-secret`        | `ghcr_pull_user`, `ghcr_pull_token`                                     | ghcr-token-refresher CronJob                                                | New GitHub PAT with read:packages, revoke the old one                                                                    | apps  |
| `apps/github-runners/runners-ref/secret.yaml`                   | `github-runners/github-app-secret`      | `github_app_id`, `github_app_installation_id`, `github_app_private_key` | runners-ref HelmRelease                                                     | Generate a new GitHub App private key, delete the old one in the App settings                                            | apps  |
| `apps/github-runners/runners-vela/secret.yaml`                  | `github-runners/github-app-secret-vela` | `github_app_id`, `github_app_installation_id`, `github_app_private_key` | runners-repos ResourceSet                                                   | Generate a new GitHub App private key, delete the old one in the App settings                                            | apps  |
| `apps/vela-preview/github-token-secret.yaml`                    | `flux-system/vela-preview-github-token` | `token`                                                                 | vela-preview Flux Provider                                                  | New GitHub PAT, revoke the old one                                                                                       | apps  |
| `apps/vela/ghcr-pull-secret.yaml`                               | `flux-system/ghcr-pull-secret`          | `.dockerconfigjson`                                                     | vela ImageRepository, ghcr-token-refresher (copies it into vela namespaces) | New GitHub PAT, revoke the old one                                                                                       | apps  |
| `apps/date-jar/secrets/ghcr-pull-secret.sops.yaml`              | `date-jar/ghcr-pull-secret`             | `.dockerconfigjson`                                                     | date-jar app and migration Job (imagePullSecrets)                           | New GitHub PAT, revoke the old one                                                                                       | apps  |
| `core/cloudflared/cloudflared-climate-ref-secret.sops.yaml`     | `binderhub/cloudflared-token`           | `TUNNEL_TOKEN`                                                          | cloudflared-climate-ref                                                     | Roll the tunnel token in the Cloudflare Zero Trust dashboard                                                             | apps  |
| `apps/immich/immich-config.sops.yaml`                           | `immich/immich-config`                  | `immich-config.json`                                                    | immich HelmRelease                                                          | Holds the OIDC client secret: needs a new Authelia client hash (see OIDC pairs). Template the JSON in the ExternalSecret | apps  |
| `networking/tailscale-operator/hermes-tailnet-target.sops.yaml` | `flux-system/hermes-tailnet-target`     | `HERMES_MAC_TAILNET_FQDN`                                               | hermes-tailnet-egress (postBuild substituteFrom)                            | None. An address, not a credential. Renaming the tailnet device is the only rotation                                     | apps  |

### Wave 4: Data and backups

| File (under `apps/production/`)                                  | Secret                                    | Keys                                                                   | Consumer                                         | Manual rotation step                                                                                     | Store           |
| ---------------------------------------------------------------- | ----------------------------------------- | ---------------------------------------------------------------------- | ------------------------------------------------ | -------------------------------------------------------------------------------------------------------- | --------------- |
| `database/clusters/date-jar-app-password.sops.yaml`              | `database/date-jar-app-password`          | `username`, `password`                                                 | CNPG managed role date_jar_app                   | None. CNPG applies the managed role password. Restart consumers                                          | db-roles        |
| `database/clusters/date-jar-migrator-password.sops.yaml`         | `database/date-jar-migrator-password`     | `username`, `password`                                                 | CNPG managed role date_jar_migrator              | None. CNPG applies the managed role password. Restart consumers                                          | db-roles        |
| `database/clusters/hindsight-postgres-password-secret.sops.yaml` | `database/hindsight-postgres-password`    | `username`, `password`                                                 | hindsight Postgres cluster                       | `ALTER ROLE` if the secret is only the bootstrap secret                                                  | db-roles        |
| `database/clusters/immich-db-credentials.sops.yaml`              | `database/immich-db-credentials`          | `username`, `password`                                                 | immich-postgres cluster                          | `ALTER ROLE` because the initdb secret applies only at first bootstrap                                   | db-roles        |
| `apps/date-jar/secrets/date-jar-migrator-password.sops.yaml`     | `date-jar/date-jar-migrator-password`     | `DATABASE_URL`                                                         | date-jar migration Job                           | Same role password as the database copy. Template the URL from the db-roles item                         | db-roles        |
| `apps/date-jar/secrets/date-jar-secrets.sops.yaml`               | `date-jar/date-jar-secrets`               | `AUTH_SECRET`, `AGENT_API_TOKEN`, `OIDC_CLIENT_SECRET`, `DATABASE_URL` | date-jar HelmRelease                             | OIDC client secret needs a new Authelia client hash. DATABASE_URL templates the db-roles password        | apps + db-roles |
| `apps/hindsight/hindsight-runtime-secret.sops.yaml`              | `hindsight/hindsight-runtime`             | `postgres-password`, `HINDSIGHT_API_TENANT_API_KEY`                    | hindsight HelmRelease                            | Postgres password shares the db-roles item. The API key is self-issued                                   | apps + db-roles |
| `apps/immich/immich-db-credentials.sops.yaml`                    | `immich/immich-db-credentials`            | `username`, `password`                                                 | immich HelmRelease                               | Same role password as the database copy                                                                  | db-roles        |
| `database/clusters/postgres-barman-s3-credentials.sops.yaml`     | `database/postgres-barman-s3-credentials` | `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`                                   | Barman object stores (postgres, immich-postgres) | Must equal the s3proxy pair below. Rotate both together                                                  | data            |
| `apps/vela-s3/secret.sops.yaml`                                  | `vela-s3/s3proxy-credentials`             | `S3PROXY_IDENTITY`, `S3PROXY_CREDENTIAL`                               | s3proxy Deployment                               | Self-chosen pair. Rotate with the Barman copy, then restart s3proxy                                      | data            |
| `monitoring/prometheus/alertmanager-hermes-secret.yaml`          | `monitoring/alertmanager-hermes`          | `token`                                                                | Alertmanager hermes webhook receiver             | Self-issued webhook token. Hermes must accept the new value first                                        | data            |
| `monitoring/prometheus/alertmanager-secret.yaml`                 | `monitoring/alertmanager-pushover`        | `user_key`, `api_token`                                                | Alertmanager pushover receiver                   | New application token in the Pushover console                                                            | data            |
| `monitoring/prometheus/alertmanager-slack-secret.yaml`           | `monitoring/alertmanager-slack`           | `webhook_url`                                                          | Alertmanager slack receiver                      | New incoming webhook in the Slack app, delete the old one                                                | data            |
| `monitoring/prometheus/grafana-oidc-secret.yaml`                 | `monitoring/grafana-oidc-secret`          | `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`                                  | Grafana instance (env)                           | Needs a new Authelia client hash (see OIDC pairs)                                                        | data            |
| `monitoring/prometheus/grafana-secret.yaml`                      | `monitoring/grafana-admin-credentials`    | `admin-user`, `admin-password`                                         | Grafana instance (env)                           | Grafana keeps the admin password in its database. Reset it with `grafana cli admin reset-admin-password` | data            |

### Wave 5: Platform

| File (under `apps/production/`)                          | Secret                                       | Keys                                                                                                                                                                                | Consumer                                      | Manual rotation step                                                                                                       | Store    |
| -------------------------------------------------------- | -------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- | -------- |
| `apps/hermes/volsync-secret.yaml`                        | `hermes/volsync-secret`                      | `KOPIA_REPOSITORY`, `KOPIA_PASSWORD`                                                                                                                                                | volsync component (Kopia mover)               | Shared repository: see Kopia repository password. Update this Secret in the same step                                      | backup   |
| `apps/home-assistant/volsync-secret.yaml`                | `home-assistant/volsync-secret`              | `KOPIA_REPOSITORY`, `KOPIA_PASSWORD`                                                                                                                                                | volsync component (Kopia mover)               | Shared repository: see Kopia repository password. Update this Secret in the same step                                      | backup   |
| `apps/media/volsync-secret.yaml`                         | `media/volsync-secret`                       | `KOPIA_REPOSITORY`, `KOPIA_PASSWORD`                                                                                                                                                | volsync component (Kopia mover)               | Shared repository: see Kopia repository password. Update this Secret in the same step                                      | backup   |
| `apps/unifi/volsync-secret.yaml`                         | `unifi/volsync-secret`                       | `KOPIA_REPOSITORY`, `KOPIA_PASSWORD`                                                                                                                                                | volsync component (Kopia mover)               | Shared repository: see Kopia repository password. Update this Secret in the same step                                      | backup   |
| `security/authelia/volsync-secret.yaml`                  | `authelia/volsync-secret`                    | `KOPIA_REPOSITORY`, `KOPIA_PASSWORD`                                                                                                                                                | volsync component (Kopia mover)               | Shared repository: see Kopia repository password. Update this Secret in the same step                                      | backup   |
| `core/pull-secrets/docker-hub.yaml`                      | `default/docker-hub-pull-secret`             | `.dockerconfigjson`                                                                                                                                                                 | Pull secret for the default namespace         | New Docker Hub access token, revoke the old one                                                                            | apps     |
| `core/flux-notifications/slack-webhook-secret.yaml`      | `flux-system/slack-webhook`                  | `address`                                                                                                                                                                           | Flux notification Provider                    | New incoming webhook in the Slack app, delete the old one                                                                  | platform |
| `core/cloudflared/cloudflared-lewelly-secret.sops.yaml`  | `cloudflared/cloudflared-lewelly-token`      | `TUNNEL_TOKEN`                                                                                                                                                                      | cloudflared-lewelly                           | Roll the tunnel token in the Cloudflare Zero Trust dashboard                                                               | platform |
| `core/external-dns/cloudflare-token.yaml`                | `external-dns/cloudflare-token`              | `CF_API_EMAIL`, `CF_DNS_API_TOKEN`                                                                                                                                                  | external-dns HelmRelease                      | New scoped Cloudflare API token (DNS edit), delete the old one                                                             | platform |
| `core/external-dns/tsig-secret.yaml`                     | `external-dns/external-dns-tsig`             | `tsig-secret`                                                                                                                                                                       | external-dns HelmRelease (Technitium RFC2136) | New TSIG key in Technitium, then delete the old one                                                                        | platform |
| `networking/tailscale-operator/operator-oauth.sops.yaml` | `tailscale/operator-oauth`                   | `client_id`, `client_secret`                                                                                                                                                        | tailscale-operator HelmRelease                | New OAuth client in the Tailscale admin console, delete the old one                                                        | platform |
| `storage/seaweedfs/identities-secret.yaml`               | `seaweedfs/seaweedfs-s3-identities`          | `seaweedfs_s3_config`                                                                                                                                                               | seaweedfs HelmRelease                         | New S3 access keys in the identities JSON, update every S3 client                                                          | platform |
| `storage/democratic-csi/democratic-secret.yaml`          | `democratic-csi/democratic-csi-iscsi-config` | `driver-config-file.yaml`                                                                                                                                                           | democratic-csi HelmRelease                    | New TrueNAS API key (and SSH key or CHAP secrets if present), revoke the old ones                                          | platform |
| `storage/ceph-cluster/ceph-external-secrets.yaml`        | `rook-ceph/rook-ceph-mon`                    | `cluster-name`, `fsid`, `mon-secret`, `admin-secret`, `ceph-external-mon-endpoints`, `ceph-username`, `ceph-secret`                                                                 | rook-ceph external cluster                    | `ceph auth` key rotation for the client and admin keys. `fsid` and `mon-secret` identify the cluster and cannot be rotated | platform |
| `security/authelia/authelia-secrets.yaml`                | `authelia/authelia-secrets`                  | `identity_validation.reset_password.jwt.hmac.key`, `session.encryption.key`, `storage.encryption.key`, `identity_providers.oidc.hmac.key`, `identity_providers.oidc.jwks.RS256.key` | authelia HelmRelease                          | `authelia storage encryption change-key` for the storage key. Session and OIDC keys log users out and invalidate tokens    | platform |
| `security/authelia/users-database.yaml`                  | `authelia/authelia-users-database`           | `users_database.yml`                                                                                                                                                                | authelia HelmRelease                          | Each user sets a new password. The file holds password hashes                                                              | platform |

### Wave 6: Cert issuers and SOPS retirement

| File (under `apps/production/`)                | Secret                          | Keys               | Consumer                     | Manual rotation step                                                                            | Store    |
| ---------------------------------------------- | ------------------------------- | ------------------ | ---------------------------- | ----------------------------------------------------------------------------------------------- | -------- |
| `bootstrap/cert-issuers/cloudflare-token.yaml` | `cert-manager/cloudflare-token` | `CF_DNS_API_TOKEN` | ClusterIssuers (ACME DNS-01) | New scoped Cloudflare API token (DNS edit). Needs the bootstrap split first (see Flux ordering) | platform |

## Rotation needing a manual step

Nearly every secret needs an action at a provider or inside a database.
The ones that need care beyond "issue a new credential":

- Kopia repository password (5 files): one shared repository, see below.
- `rook-ceph-mon`: `fsid` and `mon-secret` identify the Ceph cluster and cannot be rotated.
  Only the client and admin keys rotate, so the ciphertext of the identifiers stays harvestable.
  Treat them as identifiers and accept the residual exposure, or rebuild the cluster.
- `authelia-secrets`: changing `storage.encryption.key` needs `authelia storage encryption change-key`.
  The session and OIDC keys log everyone out.
- Postgres role passwords: CNPG managed roles apply a changed password.
  Secrets used only at `initdb` need `ALTER ROLE`.
- `unifi-secret`: the MongoDB user password is changed inside MongoDB first.
- Grafana admin password lives in Grafana's database, so changing the env var alone does nothing.
- Cloudflare, GitHub, Slack, Pushover, Tailscale, Docker Hub, TrueNAS, Technitium and VPN credentials are issued in their consoles.

### Kopia repository password

`KOPIA_PASSWORD` is the encryption key of the one shared Kopia repository, so it cannot be rotated per app.
The five `volsync-secret` files hold the same `KOPIA_REPOSITORY` and `KOPIA_PASSWORD`.
They move together in wave 5, as one Bitwarden item pair in `cluster-backup` feeding five `ExternalSecret`s.

1. Pause the VolSync `ReplicationSource`s so no mover runs mid-change.
2. Run `kopia repository change-password` once against the shared repository.
3. Update the `KOPIA_PASSWORD` item in Bitwarden.
4. Wait for all five ExternalSecrets to sync, then resume the sources.
5. Run a test snapshot and a restore from one app.

Until step 3 completes every app must keep the old password, so do not move the five files one at a time.

### OIDC pairs

Authelia holds a PBKDF2 hash of each OIDC client secret in `security/authelia/authelia.yaml`, in plain text in git.
The plaintext lives in the client app's Secret (Grafana, Immich, date-jar).
Rotating a client secret means a new plaintext in Bitwarden and a new hash in `authelia.yaml`, changed in the same step.
This couples wave 3 and 4 apps to the Authelia config, which is not a secret file.

### Shared items

One Bitwarden item can feed several `ExternalSecret`s, which keeps these in step:

- Arr and SABnzbd API keys feed the media apps and homepage.
- The Postgres role passwords feed `database` and the consuming app (template the `DATABASE_URL` from the password).
- The Barman and s3proxy credential pairs must be identical.

## Flux ordering

Current order:

```text
bootstrap (cert-manager, cert-issuers) -> external-secrets -> core -> storage, security, ...
```

This PR adds `external-secrets` to `core` and `vela-infra` (`vela-infra` had no dependencies).
Everything else depends on `core` directly or through another Kustomization, so ESO now comes before every consumer.
`external-secrets-hermes` depends on `external-secrets` and `hermes`, and `hermes` depends on `core`, so there is no loop.
ESO webhook certificates come from the self-signed `bitwarden-selfsigned` Issuer in `external-secrets`, not from cert-issuers.
cert-manager is the only thing ESO needs from `bootstrap`.

### Cycle: cert-issuers

`cert-issuers` sits in `bootstrap`, which ESO depends on.
Its Cloudflare token is the last secret to move (wave 6).
Once it is an `ExternalSecret`, `bootstrap` would wait on ESO and ESO would wait on `bootstrap`.

Fix before wave 6:

1. Split the Kustomization into `cert-manager` (the controllers) and `cert-issuers` (the issuers and token).
   `external-secrets` depends on `cert-manager`, and `cert-issuers` depends on `external-secrets`.
2. Annotate the issuer objects with `kustomize.toolkit.fluxcd.io/prune: disabled` before removing them from `bootstrap`.
   `bootstrap` has `prune: true`, so otherwise it deletes the ClusterIssuers when they leave its path.
3. Keep the `bootstrap` Kustomization name, or move cert-manager out the same way, because deleting `bootstrap` prunes cert-manager.

### Other ordering notes

- `flux-notifications` is in `core`, after ESO, so there is no loop.
  Its Slack webhook becomes an `ExternalSecret`, so an ESO outage also silences Flux alerts.
  Alertmanager still pages through Pushover and Slack.
- `pull-secrets` (Docker Hub, `default`): no loop, because the ESO, SDK server and cert-manager images are on ghcr.io and quay.io.
  Wave 5 should still check that no image in the ESO path moves to Docker Hub.
- `sops-gpg` is created out of band in `flux-system` and is not in git.
  It stays until the last Kustomization with SOPS files has none, because removing a `decryption` block while a SOPS file remains fails that Kustomization.
- `hermes-tailnet-egress` reads `hermes-tailnet-target` through `postBuild.substituteFrom` with `optional: false`.
  It already depends on `hermes`, which depends on `core`, so the secret exists before it reconciles.
  Moving the secret to an `ExternalSecret` adds a short window where it may retry.
- Storage secrets (`rook-ceph-mon`, `democratic-csi`) are consumed by `storage`, which depends on `core`.
  This means ESO already runs before them, but a fresh cluster needs the bootstrap store tokens before `core` becomes healthy.
- `vela` and `vela-preview` read `flux-system` secrets from ghcr and GitHub.
  Their ordering already follows `vela-infra`, which now follows ESO.

## End state

- All `decryption` blocks are removed from `clusters/production/*.yaml` and the app `ks.yaml` files.
- `.sops.yaml` is removed, and the `sops-gpg` Secret is deleted and its key retired.
- The `forbid-secrets` hook stays, and a check rejects any `kind: Secret` with data in git.
- `external-secrets-hermes` and the canary are removed after wave 1.
- CODEOWNERS protects `ExternalSecret`, `SecretStore` and `ClusterSecretStore` manifests and `apps/production/security/external-secrets*`.
