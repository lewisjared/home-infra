# External Secrets and Bitwarden

Flux installs External Secrets Operator (ESO) and its Bitwarden SDK server via
the `external-secrets` Kustomization, after cert-manager is ready. This first
stage scopes the sync controller to the `external-secrets` namespace. It does
not create a Bitwarden store, grant access to a Bitwarden project, or replace any
existing SOPS-managed Secret. The SDK listens on an internal Service with TLS
issued by cert-manager and accepts ingress from the ESO controller pods only.
The cluster-wide Reloader restarts the SDK when `bitwarden-tls-certs` changes.
cert-manager also manages the ESO admission webhook certificate; the chart's
separate certificate controller is disabled so it cannot read cluster Secrets.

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

- Decide which namespaces the controller should manage before expanding its
  permissions. Keep stores namespaced and machine accounts scoped to their
  own projects. A Bitwarden project grant is the access boundary; a list of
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
