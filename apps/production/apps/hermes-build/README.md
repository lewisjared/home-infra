# Hermes Build

The owner's primary Hermes gateway, in namespace `hermes-build`.
It takes Telegram and Desktop chat and holds the single kanban board for home work.

## Access

- Cluster access is view-only: the ServiceAccount is bound to the built-in `view` ClusterRole, which reads no Secrets.
- Egress reaches DNS, the Kube API, Hindsight, Miso's peer API and the public internet.
  RFC1918, CGNAT, link-local, multicast and the pod and service CIDRs are denied.
- Ingress is Traefik to the peer API on 8642, at `https://hermes-build-api.home.lewelly.com` (private gateway).
- Nothing in the pod is privileged, and there is no Docker daemon or BuildKit.
  The namespace enforces `baseline` pod security.
  The gateway starts as root for s6 but sets no privileged mode, added capabilities, host namespaces or seccomp override.
- It runs under the `agent-workload` PriorityClass (negative value, never preempts), so it is evicted before cluster workloads under pressure.
- The CPU limit of 2 stops the pod starving etcd on the control-plane nodes.

## Escalation

Anything that needs privileged access goes to Miso (the `hermes` namespace) by peer relay:
`hermes peer run miso --idempotency-key <card id>`.
Miso's peer URL from this gateway is `http://hermes.hermes.svc.cluster.local:8642`, because egress denies the private HTTPRoute address.
See [docs/hermes-peering.md](../../../../docs/hermes-peering.md).

## Secrets

Nothing secret is in git.
Two ExternalSecrets in `external-secrets.yaml` create the Secrets, through Bitwarden Secrets Manager:

- `hermes-build-secret` holds `BWS_ACCESS_TOKEN` for the `hermes-build` machine account, from the `hermes-build` ClusterSecretStore.
- `volsync-secret` holds the shared kopia `KOPIA_REPOSITORY` and `KOPIA_PASSWORD`, from the same store.

The store comes from the cluster-wide ESO change and admits only this namespace.
Copy the kopia items into the hermes-build Bitwarden project with the current values.
The password is the shared repository's encryption key, so this copy changes in the same step as the others when the repository is rotated.
Every other credential is read from Bitwarden by the gateway itself.
The pod waits for `hermes-build-secret` to sync.

## Building images

Build does not build images.
It pushes a branch and waits for a GitHub Actions workflow on the in-cluster ARC runners, which pushes to `ghcr.io`.
The repo needs an image-build workflow, and must be listed in the `runners-repos` ResourceSet
(`apps/production/apps/github-runners/runners-repos/resourceset.yaml`) to use those runners.
Rootless BuildKit is not an option, because Talos sets `user.max_user_namespaces` to 0.

## Test jobs

The ServiceAccount can create, get, list, watch and delete pods, Jobs and ConfigMaps in `hermes-build-jobs`, and read pod logs.
It cannot read Secrets or exec into pods.
That namespace enforces `restricted` pod security and has no ServiceAccount token.
It admits only pods with `priorityClassName: agent-workload`, so a test cannot preempt cluster workloads.
It is capped at 20 pods, 16 CPU and 32Gi of limits.
Its egress is DNS and the public internet only.

The cluster has no in-cluster registry (Spegel only mirrors).
Jobs pull the images the workflow pushes to `ghcr.io`.
Public packages pull as they are.
Private packages need an `imagePullSecret` with a `read:packages` token, which does not exist in `hermes-build-jobs` yet.
