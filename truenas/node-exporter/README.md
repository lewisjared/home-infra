# ZFS pool metrics

`node_exporter` runs as a TrueNAS custom app on mole and reports the state of each ZFS pool.
TrueNAS runs in a VM, so the exporter on the Proxmox host cannot see its pools.
Drive health comes from `smartctl_exporter` on the Proxmox hosts instead, because the VM only sees virtual disks.

Prometheus scrapes `http://10.10.20.20:9100/metrics` as the job `truenas-node-exporter`.
The `ZfsPoolUnhealthy`, `ZfsPoolMissing` and `ZfsMetricsMissing` alerts are in `apps/production/monitoring/prometheus/alerting-rules.yaml`.

Install or update it from the root of this repository:

```bash
scp -r truenas/node-exporter jared@10.10.20.20:/tmp/
ssh -t jared@10.10.20.20 sudo bash /tmp/node-exporter/setup.sh
```

The script prints the state of every pool, and fails when `tank` or `fast` is not reported.
