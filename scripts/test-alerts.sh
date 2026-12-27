#!/usr/bin/env bash
# Runs the promtool unit tests in tests/alerts against the Prometheus alerting rules.
set -euo pipefail

cd "$(dirname "$0")/.."
# renovate: datasource=docker depName=prom/prometheus
PROMETHEUS_IMAGE=prom/prometheus:v3.16.0

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod 755 "$work"
yq '.spec' apps/production/monitoring/prometheus/alerting-rules.yaml >"$work/rules.yaml"
cp tests/alerts/*.yaml "$work/"
chmod 644 "$work"/*

docker run --rm -v "$work:/work:ro" -w /work --entrypoint sh "$PROMETHEUS_IMAGE" \
  -c 'promtool check rules rules.yaml && promtool test rules *_test.yaml'
