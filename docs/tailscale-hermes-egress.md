# Hermes outbound access to a Tailscale peer

The Tailscale Kubernetes Operator manages a dedicated egress `ProxyGroup`
and a service for one HTTPS peer.
The proxy group admits traffic from pods labelled `app.kubernetes.io/name=hermes`
in the `hermes` namespace.
Admission guardrails limit Tailscale Service opt-ins,
reject Tailscale Ingress,
and restrict writes in the dedicated privileged `tailscale` namespace.
This setup does not advertise subnet routes, run an exit node, or change CoreDNS.
The Hermes API bearer credential is separate from the operator OAuth credential
and is not needed for the health probe.

## Bootstrap prerequisites

The operator Kustomization is **suspended in Git** as a rollout interlock,
not a security boundary.
Admission policy guards writes, not Secret reads.
The legacy `vela-preview` binding granted cluster-wide Secret reads
and workload creation outside preview namespaces.
Before adding any tailnet credentials or removing the suspension,
complete the [preview rollout pause and revocation checks](../apps/production/apps/vela-preview/README.md#verify-the-revocation)
or replace the legacy identity with preview-scoped permissions.
Verify that it cannot read or list Secrets or create workloads in `tailscale` or `hermes`.
Do not resume the operator manually;
remove the Git activation gate in a reviewed change after verifying this prerequisite.

1. In the tailnet policy, add `tag:k8s-operator` and let it own `tag:k8s-hermes-egress`.
   Grant `tag:k8s-hermes-egress` access only to the Mac on TCP 443,
   using a destination selector that actually matches that device.
   Check existing broad grants: Tailscale grants are additive.
   Do not grant blanket tailnet access or retag the Mac
   without considering the effect on its existing access.
2. In Tailscale **Trust credentials**, create an OAuth client tagged `tag:k8s-operator`,
   with write access for **Services**, **Devices Core**, and **Auth Keys**,
   as in the [operator installation guide](https://tailscale.com/docs/kubernetes-operator/install-operator).
   The operator overlay carries the SOPS-encrypted `tailscale/operator-oauth`
   Secret with `client_id` and `client_secret`.
   Rotate both fields together using the SOPS workflow.
   A Tailscale node auth key is not an OAuth client secret.
   Verify the replacement client can obtain a token with those scopes and `tag:k8s-operator`
   before committing an encrypted update.
   Don't put credentials in Helm values, the PR, shell history, or chat.
3. The SOPS-enabled operator overlay carries `flux-system/hermes-tailnet-target`.
   Its encrypted `HERMES_MAC_TAILNET_FQDN` field contains the Mac's bare MagicDNS name.
   If the Mac changes, update the encrypted field using the same SOPS workflow.
   Do not move the Secret to the egress overlay, which needs it before it can render.
   Keep the real name out of this public repository.
   Verify `https://<mac-tailnet-fqdn>/health` works from a tailnet-connected device
   before testing egress.

Without the OAuth Secret the operator won't start;
without the target Secret Flux won't apply the egress stack.
The existing Hermes Kustomization does not depend on either stack.

## Verify the egress route after deploy

```sh
flux get kustomizations tailscale-guardrails
flux get kustomizations tailscale-operator
flux get kustomizations hermes-tailnet-egress
kubectl -n tailscale get helmrelease tailscale-operator
kubectl -n hermes wait svc/hermes-mac-egress \
  --for=condition=TailscaleEgressSvcReady=true --timeout=5m
```

Verify that an unrelated namespace cannot opt a Service into Tailscale egress or ingress,
that the proxy StatefulSet schedules its pod,
and that an unapproved pod cannot reach the egress proxy.
Verify the operator-written `spec.externalName` remains unchanged after a second Flux reconciliation.
The Service uses `IfNotPresent` so Flux supplies the initial placeholder but does not reset it later.
To change its destination or ports, make a reviewed Git change and coordinate controlled recreation;
the old Service spec is not patched in place.

Run the following **inside the Hermes pod**, setting `MAC_FQDN` to the same hostname used above:

```sh
curl --fail --show-error --silent --noproxy '*' --connect-timeout 5 --max-time 20 \
  --connect-to "${MAC_FQDN}:443:hermes-mac-egress.hermes.svc.cluster.local:443" \
  "https://${MAC_FQDN}/health"
```

Expect the Hermes JSON health response.
`--connect-to` sends traffic through the in-cluster Service
while keeping the Mac name for certificate validation, TLS SNI, and the HTTP host.
Don't use `-k` or switch the peer to the service hostname:
the Tailscale certificate does not cover the Kubernetes name.

## Make the route usable by stock `hermes peer`

The probe deliberately does not depend on any change to cluster DNS.
For stock `hermes peer`, the original MagicDNS name must resolve from the Hermes pod to the egress proxy.
After the probe passes, use the [operator DNSConfig/CoreDNS integration](https://tailscale.com/docs/kubernetes-operator/egress/enable-magicdns-resolution),
or a single-name rewrite in the managed CoreDNS source.
This PR does not take ownership of the Talos-managed CoreDNS ConfigMap.
Verify a plain `curl https://$MAC_FQDN/health` from the pod before setting a peer URL.
Then verify the unauthenticated API rejects access,
register the peer using its separately managed API credential,
and run the Kanban test card.
No gateway or desktop restart is needed just to verify the egress route.

## Rollback

Remove the egress Service and let its operator finalizer finish
before removing the proxy group or uninstalling the operator.
Roll back the Flux manifests via Git, not by deleting proxy pods or generated Secrets.
Remove the now-unused tailnet grant and revoke dedicated OAuth credentials if uninstalling the operator.
