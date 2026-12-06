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

## Tools on the PVC

The image lacks the infra CLIs, so they live in `/opt/data/bin` on the PVC.
`install-tools.sh` pins and installs them (kubectl, talosctl, flux, helm, kustomize, yq, jq, gh, bws, uv).
Rerun it after a fresh PVC or a version bump:

```bash
kubectl -n hermes exec -i deploy/hermes -c main -- su -s /bin/sh hermes -c 'sh -s' < apps/production/apps/hermes/install-tools.sh
```

It installs gh as `gh-real`.
`/opt/data/bin/gh` is a wrapper that loads `GITHUB_TOKEN` from Hermes' secret sources per call,
because Hermes strips GitHub tokens from terminal children.
