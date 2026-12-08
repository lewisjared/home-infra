# Hermes peering

The cluster runs two Hermes gateways:
Miso (namespace `hermes`, operations) and Build (namespace `hermes-build`).
They and Hermes on other machines (Hermes Desktop on the Mac, other nodes)
talk to each other with stock `hermes peer`.
A peer is another gateway's `api_server`, reached with that gateway's `API_SERVER_KEY` as a bearer token.
Once a peer is registered, Bot Mode teaches each canonical Bot Chat the peer roster,
so agents can hand work across machines with `hermes peer dm` or `hermes peer run`.

Kanban stays single-host.
Each gateway keeps its own board in `kanban.db`, and Hermes has no shared board across hosts.
Desktop can open either board by switching connection.
Work crosses boards through a peer turn, for example a card whose worker runs `hermes peer run home "…"`.

## Topology

- Build to Miso stays inside the cluster, at `http://hermes.hermes.svc.cluster.local:8642`.
  Build's egress policy denies the private gateway address, so it cannot use the HTTPRoute.
- Node to cluster goes over the Tailscale subnet route to Traefik,
  then the `hermes-api` HTTPRoute to port 8642.
  The peer URL is `https://hermes-api.home.lewelly.com`.
- Cluster to node goes through the Tailscale operator egress `ProxyGroup`,
  one ExternalName Service per node, then the node's `tailscale serve --tcp=80`.
  The peer URL is `http://peer-<node>-egress.hermes.svc.cluster.local`.

Cluster to node uses plain HTTP to the egress proxy.
This avoids resolving the node's MagicDNS name inside the cluster, which would need CoreDNS changes.
The hop from the proxy to the node is WireGuard, and only Hermes pods can reach the proxy.

`hermes-api.home.lewelly.com` is on the private gateway only.
It has no Authelia in front, because the API checks its own bearer key.

## Add a node

`<node>` is a short lowercase name, such as `mac`.
`<NODE>` is the same name in upper case.

1. On the node, enable the API server in `~/.hermes/.env` and restart the gateway:

   ```sh
   API_SERVER_ENABLED=true
   API_SERVER_HOST=127.0.0.1
   API_SERVER_PORT=8642
   API_SERVER_KEY=<openssl rand -hex 32>
   ```

2. Expose it on the tailnet as a raw TCP forward:

   ```sh
   tailscale serve --bg --tcp=80 tcp://127.0.0.1:8642
   ```

   Not `--http=80`: HTTP serve routes by `Host`, so it returns 404 for the cluster's Service name.

3. In the tailnet policy, grant `tag:k8s-hermes-egress` TCP 80 on that node only.
   Tailscale grants are additive, so check existing broad grants.
   The node also needs access to the `10.10.0.0/16` subnet route to reach Traefik.

4. Store the node's bare MagicDNS name in the `cluster` Bitwarden project as `HERMES_<NODE>_TAILNET_FQDN`,
   and add a matching entry to `apps/production/networking/tailscale-operator/externalsecret.yaml`.
   External Secrets syncs it into `flux-system/hermes-tailnet-target-runtime`,
   which `hermes-tailnet-egress` substitutes from.

   ```sh
   bws secret create HERMES_<NODE>_TAILNET_FQDN <name>.<tailnet>.ts.net <cluster project id>
   ```

   Keep the real name out of plain text in this public repository.

5. Append a Service to `apps/production/networking/hermes-tailnet-egress/service.yaml`.
   Copy `peer-mac-egress`, rename it `peer-<node>-egress`, and point the annotation at `${HERMES_<NODE>_TAILNET_FQDN}`.
   The admission guardrail only admits Tailscale Services in `hermes` whose names end in `-egress`,
   with port 80 or 443 and the `hermes-egress` proxy group.

6. After Flux applies it, wait for the egress and check it from the Hermes pod:

   ```sh
   kubectl -n hermes wait svc/peer-<node>-egress \
     --for=condition=TailscaleEgressSvcReady=true --timeout=5m
   kubectl -n hermes exec deploy/hermes -c main -- \
     curl -fsS http://peer-<node>-egress.hermes.svc.cluster.local/health
   ```

7. Register each side as a peer of the other.
   Pass keys through stdin or a shell variable, not chat or shell history.

   ```sh
   # In the Hermes pod: the node's API_SERVER_KEY, read from stdin.
   printf '%s\n' "$NODE_KEY" | kubectl -n hermes exec -i deploy/hermes -c main -- su -s /bin/sh hermes -c \
     'read -r k && hermes peer add <node> --url http://peer-<node>-egress.hermes.svc.cluster.local --key "$k"'

   # On the node: the cluster's API_SERVER_KEY from /opt/data/.env.
   hermes peer add home --url https://hermes-api.home.lewelly.com --key "$HOME_KEY"
   ```

8. Test both directions:

   ```sh
   hermes peer dm home "Reply with your hostname."
   kubectl -n hermes exec deploy/hermes -c main -- su -s /bin/sh hermes -c 'hermes peer dm <node> "Reply with your hostname."'
   ```

Without the node's gateway running, the cluster's `peer dm` fails with a transport error.
Expect that for a laptop that is asleep.

## Operator prerequisites

The operator OAuth client is tagged `tag:k8s-operator` and owns `tag:k8s-hermes-egress`.
It needs write access for **Services**, **Devices Core** and **Auth Keys**.
The SOPS Secret `tailscale/operator-oauth` holds `client_id` and `client_secret`,
until wave 5 of [secrets-migration.md](secrets-migration.md) moves it to Bitwarden.
Rotate both together.

Admission guardrails reject Tailscale Ingress and limit writes in the `tailscale` namespace
to Flux, the operator and the Kubernetes controllers.

The egress Services use `IfNotPresent`, so Flux creates them but never resets the operator's `externalName`.
To change a node's ports or target, rename the Service so Flux prunes the old one and creates the new one.

## Rollback

Remove the egress Service and let its operator finalizer finish
before removing the proxy group or uninstalling the operator.
Roll back the Flux manifests via Git, not by deleting proxy pods or generated Secrets.
Remove the unused tailnet grant, and revoke the OAuth client if uninstalling the operator.
Remove a peer with `hermes peer remove <name>` on each side.
