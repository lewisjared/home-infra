#!/usr/bin/env python3
"""Check or apply the Immich photos NFS client allowlist on TrueNAS."""

import argparse
import json
import subprocess

PATH = "/mnt/tank/photos"
CLIENTS = {"10.10.20.51", "10.10.20.52", "10.10.20.53"}


def call(method, *args):
    return json.loads(subprocess.check_output(["midclt", "call", method, *args], text=True))


def photos_share():
    shares = [share for share in call("sharing.nfs.query") if share.get("path") == PATH]
    if len(shares) != 1:
        raise SystemExit(f"Expected exactly one NFS share for {PATH}, found {len(shares)}")
    share = shares[0]
    if not share["enabled"] or share["locked"] or not share["networks"]:
        raise SystemExit("Expected an enabled, unlocked share with an existing network restriction")
    return share


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Update the matching share on this TrueNAS host")
    args = parser.parse_args()

    before = photos_share()
    current = set(before["hosts"])
    desired = sorted(current | CLIENTS)
    missing = CLIENTS - current
    if missing and not args.apply:
        raise SystemExit(f"Missing allowed NFS clients: {', '.join(sorted(missing))}; use --apply to update")
    if missing:
        call("sharing.nfs.update", str(before["id"]), json.dumps({"hosts": desired}))

    after = photos_share()
    unchanged = ("id", "networks", "ro", "maproot_user", "maproot_group", "mapall_user", "mapall_group", "security")
    if set(after["hosts"]) != set(desired) or any(after[key] != before[key] for key in unchanged):
        raise SystemExit("Unexpected NFS share state after readback; inspect the share before proceeding")
    print(f"{PATH}: allowed hosts {', '.join(desired)}; network restrictions unchanged")


if __name__ == "__main__":
    main()
