# Code owners

`.github/CODEOWNERS` assigns `@lewisjared` to the paths that hold credentials, access control or the delivery pipeline.
These are SOPS files, RBAC, NetworkPolicies, `apps/production/security/`, `clusters/`, `.github/`, `tf/` and `ansible/`.
Agents can merge ordinary PRs once review and CI pass.
A PR that touches an owned path waits for the owner.

## Ruleset

CODEOWNERS only requests review.
A GitHub ruleset on `main` makes it binding.
Create it by hand under Settings, Rules, Rulesets with these settings:

- Require a pull request before merging.
- Require 0 approvals, so a PR with no owned paths merges without a human.
- Require review from Code Owners.
- Require status checks to pass: `YAML Lint`, `Markdown Lint`, `Ansible Lint` and `validate` (from `.github/workflows`).
- Block force pushes and deletion of `main`.

Agents must push as a GitHub App, not as the owner.
The owner's own approval cannot count for a PR the owner opened, so an owner-authored PR also needs a bypass or a second identity.

## Adding secrets

SOPS is being retired in favour of External Secrets Operator.
Name ExternalSecret manifests `*externalsecret*.yaml`.
Name SecretStore and ClusterSecretStore manifests `*secretstore*.yaml`.
Anything under `apps/production/security/external-secrets*/` is owned regardless of name.

The SOPS patterns stay until the last secret has moved.
SOPS file names are not uniform, so they match on `secret` and `token` in the name.
Name new encrypted files `*.sops.yaml` or `*-secret.yaml`.
Otherwise add the path to `CODEOWNERS` in the same PR.
