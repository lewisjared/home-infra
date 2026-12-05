# vela-preview

RBAC and GitHub feedback wiring for the vela repo's Flux Operator ResourceSet PR previews.
The ResourceSet/ResourceSetInputProvider themselves live in the vela repo at
`deploy/flux-preview` (applied by the `vela-preview` Kustomization; see `../vela/ks.yaml`).
This directory only holds the cluster-specific pieces the vela repo can't
know about.

## Contents

- `rbac.yaml` — the legacy `vela-preview` ServiceAccount, now intentionally unbound.
- `ks.yaml` — pauses input discovery and preview generation without deleting the ResourceSet.
- `provider.yaml` — a `notification.toolkit.fluxcd.io` `Provider`
  (`type: github`) pointed at `https://github.com/lewisjared/vela`, used to
  post commit statuses.
- `alert.yaml` — an `Alert` wired to that Provider, watching every
  `Kustomization` labelled `vela.dev/preview: "true"` in `flux-system`
  (i.e. every per-PR `vela-pr-<n>` Kustomization the ResourceSet renders).
  `eventSeverity: info` so a healthy reconcile posts a success status too,
  not just failures — this makes deploy success/failure visible as a commit
  status (`kustomization/vela-pr-<n>`) on the PR's head SHA.
- `github-token-secret.yaml` — SOPS-encrypted secret consumed by the Provider above.

## Operator step

**Mint a fine-grained GitHub PAT** scoped to `lewisjared/vela` with
commit-status write access (Repository permissions → Commit statuses: Read and write),
and re-encrypt `github-token-secret.yaml`'s `token` key
with `sops -e -i`.

## Preview rollout pause

The former preview identity could read Secrets and reconcile workloads outside preview namespaces.
Flux prunes its ClusterRole and ClusterRoleBinding when it applies this change.
The ResourceSet and its input provider are paused, not deleted;
the existing preview workloads and storage are left in place.
New previews, updates, and automatic teardown are paused.
Existing child Kustomizations may report authorisation failures until migrated.
Do not restore the old binding to clear those failures.

### Verify the revocation

From a Kubernetes administrator context with impersonation rights,
confirm the old ClusterRole and ClusterRoleBinding are absent,
then check the impersonated account with its ordinary service-account groups:

```sh
kubectl get clusterrole vela-preview --ignore-not-found -o name
kubectl get clusterrolebinding vela-preview --ignore-not-found -o name

for ns in tailscale hermes flux-system; do
  for check in 'get secrets' 'list secrets' 'create pods' 'create deployments' 'patch kustomizations'; do
    read -r verb resource <<EOF
$check
EOF
    kubectl auth can-i "$verb" "$resource" --namespace "$ns" \
      --as=system:serviceaccount:flux-system:vela-preview \
      --as-group=system:serviceaccounts \
      --as-group=system:serviceaccounts:flux-system \
      --as-group=system:authenticated
  done
done
```

The first command should return no objects;
every authorisation check should return `no`.
Check the ResourceSet and input provider still exist with `fluxcd.controlplane.io/reconcile: disabled`.
Verify that existing preview namespace and workload inventories did not shrink.

### Restore previews with narrower permissions

Use trusted, reviewed templates to provision a namespace pair, a per-PR ServiceAccount,
and RoleBindings scoped to that pair.
Keep cluster-scoped objects such as Namespaces, PersistentVolumes and ClusterRoleBindings
out of the PR-sourced reconciliation step;
provision them from trusted templates only where needed.
Impersonate the scoped account for the PR Kustomization and each HelmRelease,
so chart rendering cannot bypass the permission boundary.
Run a canary PR through create, update and close before reenabling the input provider.
The canary must also deny Secret reads and workload writes in `tailscale`, `hermes`, `flux-system`, and another PR's namespaces.

## Deferred: immediate reconcile nudge

The original design added a `notification.toolkit.fluxcd.io` `Receiver` so an
in-cluster caller could force the `vela-preview-prs`
`ResourceSetInputProvider` to reconcile right after a preview image is pushed,
rather than waiting for its poll interval.
That is not possible with a GOTK `Receiver`:
its `spec.resources[].kind` schema only accepts core Flux source/GOTK kinds
(`GitRepository`, `Kustomization`, `ImagePolicy`, …),
not the flux-operator `ResourceSetInputProvider` CRD.
The `Receiver` was dropped rather than shipped invalid.

The RSIP already polls every 1 minute (vela `deploy/flux-preview`, tightened in vela #396), so discovery latency is bounded without a nudge.
If a true push-triggered reconcile is wanted later, the flux-operator-native
path is to annotate the RSIP with `reconcile.fluxcd.io/requestedAt` from an
in-cluster actor with RBAC on the object — a different mechanism from a GOTK
`Receiver`, tracked as a follow-up.
