# Hermes vault sync

Syncthing runs in the Hermes pod and can see only the wiki subtree of the Hermes data PVC.
The synced folder on the laptop is itself an Obsidian vault: `Start Here.md` is at its root.
No notes, device identifiers, or keys are stored in Git.
Deployment does not pair any devices or create a share.

## Pair a laptop over Tailscale

1. Connect to the existing private subnet route.
   Get the Cilium-assigned address using `kubectl -n hermes get svc hermes-vault-sync`.
   Use `tcp://<EXTERNAL-IP>:22000` as the server device address in the laptop Syncthing configuration.
   Do not forward that port on the internet-facing router.
2. From an authorised Kubernetes client, run `kubectl -n hermes port-forward deploy/hermes 18384:8384` and open `http://127.0.0.1:18384`.
   The GUI has no Kubernetes Service or ingress.
   Keep the forward loopback-only.
   Set a GUI username and password.
   Exchange device IDs via **Actions → Show ID**; add each device on the other instance.
   Do not enable Introducer or Auto Accept.
3. On the server add a **Send & Receive** folder `second-brain` at `/vault`; share it only with the paired laptop.
   On the laptop accept into a new empty directory, also in **Send & Receive** mode.
   Add `/.obsidian`, `/raw` and `/.git` to the laptop's ignore patterns before syncing;
   Syncthing does not copy `.stignore`.
   On the laptop, disable global discovery, relays, and NAT traversal if that instance only uses private peers.
   The server has these disabled.
4. When Syncthing reports Up to Date, open that directory with Obsidian's **Open folder as vault**.
   Open `Start Here.md`.
   Create a disposable Markdown note on the laptop and check that Hermes can find it; then edit it on the server and confirm the change comes back.

Both devices can overwrite or delete synced files.
Before using the share, verify a recent successful backup of the Hermes data PVC.
Enable versioning on the laptop if desired;
Syncthing only versions changes received from another device.
Keep sensitive originals outside the synced folder.

## Rollback

Unshare the folder or pause the peer before rolling back the HelmRelease.
Rolling back removes the listener and does not undo edits already synced.
The server wiki remains on the existing Hermes PVC; a separate PVC holds Syncthing's device identity and index.
