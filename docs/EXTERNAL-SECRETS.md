# External Secrets and Bitwarden

Flux installs External Secrets Operator (ESO) and its Bitwarden SDK server via
the `external-secrets` Kustomization, after cert-manager is ready.
`core` and `vela-infra` depend on it, so ESO is running before anything that consumes a secret.
The controller is cluster-wide with the controller class `cluster`.
It processes `ClusterSecretStore` and `SecretStore`, but not `ClusterExternalSecret`, generators or `PushSecret`.
The SDK listens on an internal Service with TLS
issued by cert-manager and accepts ingress from the ESO controller pods only.
The cluster-wide Reloader restarts the SDK when `bitwarden-tls-certs` changes.
cert-manager also manages the ESO admission webhook certificate, and the chart's
separate certificate controller is disabled so it cannot read cluster Secrets.

The controller can read and write Secrets in every namespace, so a store's `spec.conditions` and the
Bitwarden project grant are the access boundary, not the controller's RBAC.
`docs/secrets-migration.md` lists every secret to move, its store and its wave.

## Controller classes

Two controllers run in `external-secrets`:

- `external-secrets` is cluster-wide and uses class `cluster`.
- `external-secrets-hermes` is scoped to the `hermes` namespace and uses class `hermes`.
  It is retired after the hermes store works.

A controller reconciles a store when `spec.controller` is empty or equals its class.
Set `spec.controller: cluster` on every `ClusterSecretStore`, so the hermes controller never sees it.
Set `spec.controller: hermes` on any `SecretStore` in `hermes` until that controller is gone,
because an empty value would be reconciled by both controllers.

## Stores

`apps/production/security/external-secrets-stores/clustersecretstores.yaml` defines one `ClusterSecretStore` per Bitwarden Secrets Manager project.
The `external-secrets-stores` Kustomization applies it after `external-secrets` is healthy, because the HelmRelease installs the CRD:

| Store          | Bitwarden project | Bootstrap Secret in `external-secrets` | Machine account |
| -------------- | ----------------- | -------------------------------------- | --------------- |
| `cluster`      | cluster           | `cluster-auth`                         | Miso            |
| `hermes-ops`   | hermes-ops        | `hermes-ops-auth`                      | Miso            |
| `hermes-build` | hermes-build      | `hermes-build-auth`                    | Build           |

The plan also allows only three machine accounts: the owner's laptop, Miso and Build.
So `cluster` and `hermes-ops` share Miso's token, which can write both projects.
An `ExternalSecret` in a cluster namespace that names a hermes-ops item by UUID could therefore read it.
ExternalSecret manifests need owner review under CODEOWNERS, and Miso is cluster-admin anyway, so this is accepted.

Each store reads its token from the Secret `<store>-auth` in `external-secrets`, key `token`.
Name ExternalSecret manifests `*externalsecret*.yaml` and store manifests `*secretstore*.yaml` so CODEOWNERS matches them.
An `ExternalSecret` may set `remoteRef.key` to an item name instead of a UUID.
The provider then looks the name up in the store's `projectID`, so names must be unique within each project.

The namespaces each store serves are in `spec.conditions` and are listed in `docs/secrets-migration.md`.

## Bootstrap a store token

Do this once per store, from an authorised admin terminal, before the store can become `Ready`.
The token is never committed, even encrypted.

1. In Bitwarden **Secrets Manager** (not Password Manager), create the project for the store.
2. Use the machine account from the table above.
   Issue the stores an access token separate from the gateway's, so either can be revoked alone.
   `cluster` and `hermes-ops` share one store token.
3. Save the access token in the owner's Bitwarden **Password Manager** as the recovery copy.
   A fresh cluster needs it, because ESO cannot fetch its own token.
4. Create the bootstrap Secret.
   This prompts without echoing the token and does not pass it as an argument.
   Do not run it with shell tracing enabled.
   Set `STORE` to the store name, for example `cluster`.

   ```bash
   (
     set +x
     set -o pipefail
     STORE=cluster
     read -rs -p "Bitwarden ${STORE} access token: " token || exit 1
     printf '\n' >&2
     [[ -n "$token" ]] || exit 1
     printf '%s' "$token" | kubectl -n external-secrets create secret generic "${STORE}-auth" \
       --from-file=token=/dev/stdin
   )
   ```

5. Check the store.

   ```sh
   kubectl wait clustersecretstore/cluster --for=condition=Ready --timeout=2m
   ```

To rotate a token, issue a new one on the same machine account, delete and recreate the Secret with the steps above, then revoke the old token.
Update the recovery copy in the same sitting.
Miso's machine account has write access to the cluster projects, so it can create and rotate app secrets.

## Canary setup

1. Wait for Flux and the SDK certificate:

   ```sh
   kubectl -n flux-system wait kustomization/external-secrets --for=condition=Ready --timeout=5m
   kubectl -n external-secrets wait certificate/bitwarden-sdk --for=condition=Ready --timeout=2m
   kubectl -n external-secrets rollout status deployment/bitwarden-sdk-server --timeout=2m
   ```

2. In Bitwarden **Secrets Manager** (not Password Manager), create a dedicated
   canary project with a disposable test item. Give a new machine account access
   only to that project. Start with read-only access; the canary needs to fetch,
   not push. Do not reuse an existing application token. Keep a secure recovery
   copy of the bootstrap token outside Git and outside the cluster.
3. From an authorised admin terminal, bootstrap the token once. This Bash
   example prompts without echoing the token and does not pass it as a command
   argument. Don't run it with shell tracing enabled. This out-of-band Secret
   must not be committed, even in encrypted form.

   ```bash
   (
     set +x
     set -o pipefail
     read -rs -p 'Bitwarden canary access token: ' token || exit 1
     printf '\n' >&2
     [[ -n "$token" ]] || exit 1
     printf '%s' "$token" | kubectl -n external-secrets create secret generic bitwarden-canary-auth \
       --from-file=token=/dev/stdin
   )
   ```

4. In a follow-up PR, add the following resources to the ESO overlay once the
   Bitwarden IDs are available. These are references, not secret values. Use the
   Bitwarden EU API and identity URLs explicitly if the organisation is on the
   EU cloud. This example uses the US defaults.

   ```yaml
   apiVersion: external-secrets.io/v1
   kind: SecretStore
   metadata:
     name: bitwarden-canary
     namespace: external-secrets
   spec:
     provider:
       bitwardensecretsmanager:
         bitwardenServerSDKURL: https://bitwarden-sdk-server.external-secrets.svc.cluster.local:9998
         organizationID: REPLACE_WITH_ORG_UUID
         projectID: REPLACE_WITH_CANARY_PROJECT_UUID
         caProvider:
           type: Secret
           name: bitwarden-tls-certs
           key: ca.crt
         auth:
           secretRef:
             credentials:
               name: bitwarden-canary-auth
               key: token
   ---
   apiVersion: external-secrets.io/v1
   kind: ExternalSecret
   metadata:
     name: bitwarden-canary
     namespace: external-secrets
   spec:
     refreshInterval: 1m
     secretStoreRef:
       kind: SecretStore
       name: bitwarden-canary
     target:
       name: bitwarden-canary
       creationPolicy: Owner
     data:
       - secretKey: canary
         remoteRef:
           key: REPLACE_WITH_CANARY_ITEM_UUID
   ```

5. Verify the store and sync both report `Ready`. Then edit the disposable item
   in Bitwarden and verify that a test workload consumes the new value without
   logging it. If the workload reads it through an environment variable, restart
   the workload before testing again. Record the initial sync and rotated-value
   checks before broadening ESO's scope.

   ```sh
   kubectl -n external-secrets wait secretstore/bitwarden-canary --for=condition=Ready --timeout=2m
   kubectl -n external-secrets wait externalsecret/bitwarden-canary --for=condition=Ready --timeout=2m
   ```

## Production migration

- Keep machine accounts scoped to their own projects and each store's
  `spec.conditions` narrow. A Bitwarden project grant is the access boundary, and a list of
  UUIDs in Git is not. Restrict who can change stores or create workloads in
  namespaces holding bootstrap credentials.
- Use a new Secret name for initial migration to avoid Flux prune deleting a
  Secret that ESO is also managing. Set the required Secret type and preserve
  the key names; switch the consumers only after the new Secret is ready.
- Issue replacements at the original provider, put them directly in Bitwarden,
  verify consumers, then revoke old credentials and remove their SOPS manifests.
  Removing or re-encrypting a public file does not invalidate its old credentials.
- Document token rotation and fresh-cluster recovery before migrating storage,
  backup, or access credentials. Verify SDK TLS after certificate renewals.
  Treat deleting the ESO namespace or uninstalling its CRDs as destructive once
  there are live consumers.
