# Hermes Build

The owner's primary Hermes gateway, in namespace `hermes-build`.
It takes Telegram and Desktop chat and holds the single kanban board for home work.

## Access

- Cluster access is view-only: the ServiceAccount is bound to the built-in `view` ClusterRole, which reads no Secrets.
- Egress reaches DNS, the Kube API, Hindsight, Miso's peer API and the public internet.
  RFC1918, CGNAT, link-local, multicast and the pod and service CIDRs are denied.
- Ingress is Traefik to the peer API on 8642, at `https://hermes-build-api.home.lewelly.com` (private gateway).
- Nothing in the pod is privileged.
- Image builds use a rootless BuildKit sidecar (uid 1000) reached on pod loopback, `tcp://127.0.0.1:1234`.
  `BUILDKIT_HOST` is set and an init container copies in `buildctl`.
- `docker run`, compose and any other Docker daemon use do not work. Run tests as Jobs in `hermes-build-jobs` instead.
- The namespace enforces `privileged` pod security and audits `baseline`.
  Baseline rejects the sidecar's explicit `Unconfined` seccomp profile, which rootless BuildKit needs because the Talos kubelet defaults pods to `RuntimeDefault`.
  `restricted` is out because the gateway image starts as root.
- It runs under the `agent-workload` PriorityClass (negative value, never preempts), so it is evicted before cluster workloads under pressure.
- CPU limits (2 main, 8 BuildKit) stop a build starving etcd on the control-plane nodes.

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

## Test jobs

The ServiceAccount can create, get, list, watch and delete pods, Jobs and ConfigMaps in `hermes-build-jobs`, and read pod logs.
It cannot read Secrets or exec into pods.
That namespace enforces `restricted` pod security and has no ServiceAccount token.
It admits only pods with `priorityClassName: agent-workload`, so a test cannot preempt cluster workloads.
It is capped at 20 pods, 16 CPU and 32Gi of limits.
Its egress is DNS and the public internet only.

The cluster has no in-cluster registry (Spegel only mirrors).
Jobs pull images BuildKit pushes to `ghcr.io`, using the GitHub App.
