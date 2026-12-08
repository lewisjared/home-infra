---
name: merge-policy
description: "Use before merging or approving a PR in a home repository: which PRs an agent may merge and which wait for the owner."
version: 1.0.0
metadata:
  hermes:
    tags: [github, review, policy]
---

# Merge policy

Merge a PR yourself only when all of these hold:

1. The change is simple and you have reviewed the diff.
2. CI is green.
3. No path below is touched.

Leave the PR open for the owner when it touches any of:

- credentials or SOPS files
- RBAC
- network policy
- security configuration
- `clusters/`
- `tf/`
- `ansible/`
- `.github/`

Say in the PR which rule applies and ask the owner for review.
CODEOWNERS enforces the same list, so a blocked merge means the PR belongs to the owner.
