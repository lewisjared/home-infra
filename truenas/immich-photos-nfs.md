# Immich photos NFS export

TrueNAS on mole owns the `/mnt/tank/photos` dataset and export. Flux owns only the
[Kubernetes PV](../apps/production/apps/immich/library-pv.yaml). Merging a PR does not change the TrueNAS share.

The PV mounts `10.10.30.20:/mnt/tank/photos`. TrueNAS filters on the **client** address, not on the
server address. Keep the existing `10.10.30.0/24` network allowance and add only the Talos node IPs
(`10.10.20.51`, `10.10.20.52`, `10.10.20.53`) as hosts. Do not widen access to the entire node subnet or
change root squash. An NFSv4 `No such file or directory` error can occur when the export is not
visible to the client, even though the ZFS dataset is mounted.

## Apply and verify

Copy `immich-photos-nfs.py` to the **TrueNAS guest**, not the Proxmox host. Run this on the guest with
an account authorized to administer shares:

```sh
python3 immich-photos-nfs.py          # read-only check; exits nonzero if hosts are missing
python3 immich-photos-nfs.py --apply  # explicitly add missing hosts; safe to rerun
exportfs -s | awk '$1 == "/mnt/tank/photos"'
```

Check that the active export lists each node and still has `root_squash`. Kubelet retries failed
mounts without a pod deletion. Verify the HelmRelease, the ready deployment, and the server ping:

```sh
kubectl -n immich get helmrelease immich
kubectl -n immich rollout status deployment/immich-server --timeout=5m
curl --fail https://immich.home.lewelly.com/api/server/ping
```

If the allowlist change needs to be reversed, remove only the new host entries from the photos share
in the TrueNAS UI. Leave the dataset, existing network restriction, and Kubernetes PV/PVC in place.
