# Hermes deployment notes

This deployment is the current privileged diagnostics instance:
it runs with a cluster-wide read-only diagnostic ServiceAccount, debug subresource access
(`pods/exec`, `pods/attach`, `pods/portforward`), and private URL access enabled for in-cluster troubleshooting.

Hermes profiles and chat allowlists are useful administration tools, but they are not a hard security boundary.
If normal chat usage should be separated from cluster diagnostics,
create a second Hermes deployment rather than only adding a second profile inside this pod.

Recommended split path:

1. Keep this instance as `hermes-admin`/diagnostics with restricted admin-only
   chat channels, the diagnostic RBAC, and private URL access.
2. Add a separate non-privileged `hermes` instance with its own namespace or
   labels, ServiceAccount, Secret, PVC, NetworkPolicy, and bot identity/channel.
3. Give the normal instance no Kubernetes API RBAC, keep
   `HERMES_ALLOW_PRIVATE_URLS` disabled, and add egress policy excluding RFC1918/cluster destinations.
4. Route day-to-day chat to the non-privileged instance;
   use the privileged instance only for trusted cluster administration.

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

Application secrets such as `GITHUB_TOKEN` live in Bitwarden Secrets Manager
(project `1b86225f-e147-4c16-9383-b47500348d9b`), not in `hermes-secret.yaml`.
Hermes strips GitHub tokens from terminal children, so tools load them through Hermes's secret loader.
`hermes-secret.yaml` only holds `BWS_ACCESS_TOKEN`, which can read and write that project.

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
