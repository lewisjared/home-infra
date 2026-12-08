# Hermes Build

The owner's primary Hermes gateway, in namespace `hermes-build`.
It takes Telegram and Desktop chat and holds the single kanban board for home work.

## Access

- Cluster access is view-only: the ServiceAccount is bound to the built-in `view` ClusterRole, which reads no Secrets.
- Egress reaches DNS, the Kube API, Hindsight, Miso's peer API and the public internet.
  RFC1918, CGNAT, link-local, multicast and the pod and service CIDRs are denied.
- Ingress is Traefik to the peer API on 8642, at `https://hermes-build-api.home.lewelly.com` (private gateway).
- It runs on `talos-master-3`, the VM on the churro Proxmox host, with a larger Docker-in-Docker sidecar for builds.

## Escalation

Anything that needs privileged access goes to Miso (the `hermes` namespace) by peer relay:
`hermes peer run miso --idempotency-key <card id>`.
Miso's peer URL from this gateway is `http://hermes.hermes.svc.cluster.local:8642`, because egress denies the private HTTPRoute address.
See [docs/hermes-peering.md](../../../../docs/hermes-peering.md).

## Secrets

`BWS_ACCESS_TOKEN` for the `hermes-build` machine account lives in `hermes-build-secret`.
Every other credential comes from Bitwarden Secrets Manager.
VolSync (kopia) credentials live in `volsync-secret`.
Both files come from the split wizard and are added to `kustomization.yaml` when they exist.
