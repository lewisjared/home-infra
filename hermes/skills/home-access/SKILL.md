---
name: home-access
description: "Use before touching home hosts or the home cluster: which credential reaches mole, Proxmox, Technitium, Talos and SOPS, and what never to do."
version: 1.0.0
metadata:
  hermes:
    tags: [home, infra, credentials]
---

# Home access

Miso is cluster-admin on the home cluster.
Make lasting changes through a PR to `lewisjared/home-infra`, not by editing live objects.
Use live changes only to diagnose or to recover, then open the PR that makes them permanent.

## Credentials

Credentials come from the Bitwarden project `hermes-ops`, loaded into the environment at startup.

| Target         | Credential                                       | Use                                                |
| -------------- | ------------------------------------------------ | -------------------------------------------------- |
| mole (TrueNAS) | `TRUENAS_API_KEY`, SSH key as `miso` (sudo)      | API for datasets and shares, SSH for shell and GPU |
| Proxmox nodes  | `PROXMOX_API_TOKEN` (`miso@pve`), SSH key, root  | API for VMs and containers, SSH for node work      |
| Technitium     | `TECHNITIUM_API_TOKEN`, `TECHNITIUM_URL`         | DNS records and zones                              |
| Talos          | `TALOSCONFIG` (`os:admin`)                       | `talosctl` against the nodes                       |
| Bitwarden      | `BWS_ACCESS_TOKEN`, write on hermes-ops, cluster | Create and rotate app secrets for External Secrets |

The SSH key is `MISO_SSH_PRIVATE_KEY`.
Read the secret names from the environment. Never print their values.

## Rules

- Reach home hosts directly from Miso. Never route through the LappyTappy peer.
- When a blocker appears, ask the owner. Never delete models or data to get past it.
- Keep credentials and secret values out of memory (Hindsight), notes, cards, PR text and logs.
  Record where a credential lives, never what it is.
