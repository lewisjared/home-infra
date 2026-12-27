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

pools=""
for _ in $(seq 15); do
  metrics=$(curl -fsS -m 5 http://10.10.20.20:9100/metrics 2>/dev/null) || metrics=""
  pools=$(grep '^node_zfs_zpool_state.* 1$' <<<"$metrics" || true)
  if grep -q '^node_scrape_collector_success{collector="zfs"} 1$' <<<"$metrics" &&
    grep -q 'zpool="tank"' <<<"$pools" && grep -q 'zpool="fast"' <<<"$pools"; then
    echo "$pools"
    exit 0
  fi
  sleep 2
done
echo "node-exporter does not report both tank and fast, check: docker logs $APP" >&2
echo "pools reported: ${pools:-none}" >&2
exit 1
