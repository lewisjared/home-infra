# Generate machine secrets for the cluster
resource "talos_machine_secrets" "this" {
  talos_version = var.talos_version

  # A changed talos_version regenerates every CA and cluster secret, so tuppr upgrades must not touch it.
  lifecycle {
    ignore_changes = [talos_version]
  }
}
