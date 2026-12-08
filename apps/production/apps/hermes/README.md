# Hermes deployment notes

This deployment is Miso, the privileged ops gateway.
Its ServiceAccount is bound to `cluster-admin`,
and it has private URL access enabled for LAN and tailnet administration.
Changes to its RBAC, credentials or egress need owner review.

Hermes profiles and chat allowlists are not a hard security boundary.
Day-to-day chat therefore belongs on a separate gateway rather than a profile inside this pod.

## Planned split

The current design is a second gateway, `hermes-build`, in its own namespace.
It is the owner's primary gateway and holds the single kanban board for home work.
Miso stays the only privileged gateway.

- Build gets the built-in `view` ClusterRole, which excludes Secrets.
- Build has internet egress only, plus Hindsight, the Kube API, cluster DNS and Miso's peer API on 8642.
- Build hands ops work to Miso through a relay profile that calls `hermes peer run miso`.
- Miso no longer keeps its own kanban board.
- Both gateways share Hindsight, and credentials never go into memory.

## Split setup wizard

`scripts/hermes-split-wizard.sh` walks the owner through the steps only they can do for the Miso and Build split.
These are the Bitwarden projects and machine accounts, the GitHub App and ruleset, the Build Telegram bot,
Miso's SSH key, the TrueNAS, Proxmox and Technitium tokens and the Talos config.
It also creates the ESO bootstrap Secrets, which never enter git.
Each stage can be skipped, and a re-run resumes where it stopped.

## Model provider: ChatGPT subscription

Hermes uses the `openai-codex` provider, which bills against the ChatGPT plan rather than per API token.
Credentials live in `/opt/data/auth.json` on the PVC, so they survive restarts and are backed up by VolSync.

Log in with the device-code flow, then select the provider and model:

```bash
kubectl -n hermes exec -it deploy/hermes -c main -- hermes auth add openai-codex
kubectl -n hermes exec -it deploy/hermes -c main -- hermes model
```

Re-run `hermes auth add openai-codex` if the logs report a dead refresh token.

## Webapp

Application secrets such as `GITHUB_TOKEN` live in the Bitwarden Secrets Manager project `hermes-ops`
(`1b86225f-e147-4c16-9383-b47500348d9b`).
Hermes strips GitHub tokens from terminal children, so tools load them through Hermes's secret loader.
The Secret `hermes-runtime` only holds `BWS_ACCESS_TOKEN` (Miso's gateway token, read and write on hermes-ops and cluster).
`externalsecret.yaml` syncs it from the `hermes-ops` store.
Children lose it with the other tokens, so the Secret is also mounted at `/etc/hermes-runtime`.
The `gh` wrapper on the PVC (`/opt/data/bin/gh`) reads it from there before loading `GITHUB_TOKEN`.
`git` uses that wrapper as its credential helper.

The gateway serves the Webapp at <https://hermes.home.lewelly.com>, signed in through Authelia.
Its settings live in `/opt/data/config.yaml` on the PVC.
Port 9119 must match the Service, HTTPRoute and NetworkPolicy.
The trusted proxy range is the pod CIDR, which only Traefik can reach on 9119.

```bash
kubectl -n hermes exec -it deploy/hermes -c main -- sh -c '
  hermes config set webapp.enabled true
  hermes config set webapp.host 0.0.0.0
  hermes config set webapp.port 9119
  hermes config set webapp.public_url https://hermes.home.lewelly.com
  hermes config set dashboard.trusted_proxies "[10.244.0.0/16]"'
kubectl -n hermes rollout restart deploy/hermes
```

## Peering

The API server listens on 8642 for `hermes peer` from other gateways,
at `https://hermes-api.home.lewelly.com` on the private gateway.
Its key is `API_SERVER_KEY` in `/opt/data/.env`.
See [docs/hermes-peering.md](../../../../docs/hermes-peering.md) to add a node.

## Skills

Skills in `hermes/skills/<name>/SKILL.md` are shipped as one `hermes-skill-<name>` ConfigMap each,
mounted read-only at `/opt/skills/<name>`.
Hermes reads them through `skills.external_dirs`, which lives in `/opt/data/config.yaml` on the PVC.
Set it once per gateway:

```bash
kubectl -n hermes exec -it deploy/hermes -c main -- hermes config set skills.external_dirs '[/opt/skills]'
```

Local skills on the PVC win on a name clash, so rename a PVC skill before relying on the versioned one.
