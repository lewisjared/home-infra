#!/usr/bin/env bash
# Installs or updates the node-exporter app on TrueNAS.
# Run as root from a copy of this directory. Safe to run again.
set -euo pipefail

APP=node-exporter
SRC=$(cd "$(dirname "$0")" && pwd)

[[ $EUID -eq 0 ]] || { echo "run as root: sudo bash $0" >&2; exit 1; }

compose=$(jq -Rs . <"$SRC/compose.yaml")
if [[ $(midclt call app.query "[[\"name\",\"=\",\"$APP\"]]" | jq length) -gt 0 ]]; then
  midclt call -j app.update "$APP" "{\"custom_compose_config_string\": $compose}" >/dev/null
else
  midclt call -j app.create \
    "{\"custom_app\": true, \"app_name\": \"$APP\", \"custom_compose_config_string\": $compose}" >/dev/null
fi

for _ in $(seq 15); do
  if metrics=$(curl -fsS http://127.0.0.1:9100/metrics 2>/dev/null); then
    grep '^node_zfs_zpool_state.* 1$' <<<"$metrics" && exit 0
    echo "node-exporter is up but reports no ZFS pools" >&2
    exit 1
  fi
  sleep 2
done
echo "node-exporter did not start, check: docker logs $APP" >&2
exit 1
