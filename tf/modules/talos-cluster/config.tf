# Load manifests for inline deployment
locals {
  cilium_manifest = file("${path.module}/../../manifests/cilium/cilium-install.yaml")

  # Gateway API CRDs fetched from GitHub at bootstrap
  # Keep in step with the live CRDs, because talosctl upgrade-k8s re-applies these.
  gateway_api_version  = "v1.7.0"
  gateway_api_crds_url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/${local.gateway_api_version}/standard-install.yaml"

  # Registries proxied by the in-cluster Spegel P2P image cache
  spegel_mirror_registries = [
    "docker.io",
    "ghcr.io",
    "quay.io",
    "gcr.io",
    "registry.k8s.io",
    "public.ecr.aws",
    "mcr.microsoft.com",
  ]

  # Common patches applied to all nodes
  common_patches = [
    yamlencode({
      machine = {
        network = {
          nameservers = var.network_nameservers
        }
        features = {
          kubePrism = {
            enabled = true
            port    = 7445
          }
        }
        registries = {
          mirrors = {
            for reg in local.spegel_mirror_registries : reg => {
              endpoints    = ["http://127.0.0.1:29999"]
              overridePath = true
            }
          }
        }
        # Stops huge page requests stalling when memory is fragmented.
        # To roll back, set this to madvise, because Talos cannot restore the default if it is removed.
        sysfs = {
          "kernel.mm.transparent_hugepage.defrag" = "defer"
        }
        # Spegel requires containerd to keep unpacked layer blobs so peers
        # can serve them.
        # Talos defaults discard_unpacked_layers = true.
        files = [
          {
            op      = "create"
            path    = "/etc/cri/conf.d/20-customization.part"
            content = <<-EOT
              [plugins."io.containerd.cri.v1.images"]
                discard_unpacked_layers = false
            EOT
          },
        ]
        # Kubelet image GC — defaults (85%/80%)
        kubelet = {
          extraConfig = {
            # Node-wide on cgroup v2. Let the Actions runner and pytest controller
            # report a killed worker instead of losing the entire container.
            singleProcessOOMKill        = true
            imageGCHighThresholdPercent = 75
            imageGCLowThresholdPercent  = 65
          }
          # Bind-mount the host paths the iscsi-tools extension populates
          # into the kubelet's mount namespace so CSI node DaemonSets
          # (democratic-csi) can hostPath-mount /etc/iscsi and /var/lib/iscsi.
          # Without these, kubelet's view of /etc/iscsi is overlay-masked
          # and hostPath.type=Directory checks fail.
          extraMounts = [
            {
              destination = "/etc/iscsi"
              type        = "bind"
              source      = "/etc/iscsi"
              options     = ["bind", "rshared", "rw"]
            },
            {
              destination = "/var/lib/iscsi"
              type        = "bind"
              source      = "/var/lib/iscsi"
              options     = ["bind", "rshared", "rw"]
            },
          ]
        }
      }
    })
  ]

  # Control plane specific patches
  controlplane_patches = concat(local.common_patches, [
    # Enable Kubernetes Talos API Access for tuppr (upgrade controller)
    yamlencode({
      machine = {
        features = {
          kubernetesTalosAPIAccess = {
            enabled                     = true
            allowedRoles                = ["os:admin"]
            allowedKubernetesNamespaces = ["system-upgrade"]
          }
        }
      }
    }),
    # Disable default CNI and kube-proxy for Cilium
    yamlencode({
      cluster = {
        network = {
          cni = { name = "none" }
        }
        proxy                          = { disabled = true }
        allowSchedulingOnControlPlanes = true
      }
    }),
    # Gateway API CRDs fetched from GitHub URL at bootstrap
    yamlencode({
      cluster = {
        extraManifests = [
          local.gateway_api_crds_url
        ]
      }
    }),
    # Cilium CNI as inline manifest (templated with our Helm values)
    yamlencode({
      cluster = {
        inlineManifests = [
          {
            name     = "cilium"
            contents = local.cilium_manifest
          }
        ]
      }
    })
  ])

  # GPU patch - applied only to nodes with gpu_enabled = true
  gpu_patch = yamlencode({
    machine = {
      install = {
        # Also write the GPU kernel args into machine config so Talos applies
        # them on the next upgrade/install path, not only on fresh image boots.
        extraKernelArgs = [
          "amdgpu.gttsize=49152",
          "ttm.pages_limit=12582912",
        ]
      }
      kernel = {
        modules = [
          { name = "drm" },
          { name = "ttm" },
          { name = "amdgpu" },
        ]
      }
      nodeLabels = {
        "gpu"              = "amd-igpu"
        "gpu.amd.com/gfx"  = "gfx1036"
        "gpu.amd.com/type" = "granite-ridge-igpu"
      }
    }
  })
}

# Generate control plane machine configuration
data "talos_machine_configuration" "controlplane" {
  for_each = var.control_plane_nodes

  cluster_name       = var.cluster_name
  cluster_endpoint   = var.cluster_endpoint
  machine_type       = "controlplane"
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos_version
  kubernetes_version = var.kubernetes_version

  config_patches = concat(
    local.controlplane_patches,
    # GPU patch - only for nodes with gpu_enabled
    each.value.gpu_enabled ? [local.gpu_patch] : [],
    # Per-node extra labels (e.g. esphome=true). Kept in machine config so they
    # survive a node rebuild, unlike a manual `kubectl label`.
    length(each.value.node_labels) > 0 ? [yamlencode({
      machine = { nodeLabels = each.value.node_labels }
    })] : [],
    [
      # Talos v1.12 requires hostname via the dedicated HostnameConfig
      # document; setting machine.network.hostname alongside it (or on its
      # own) trips "static hostname is already set in v1alpha1 config".
      yamlencode({
        apiVersion = "v1alpha1"
        kind       = "HostnameConfig"
        hostname   = each.key
        auto       = "off"
      }),
      yamlencode({
        machine = {
          network = {
            interfaces = concat(
              # Primary NIC (Kubernetes network, VLAN 20).
              # Match by MAC, not the kernel name: Talos uses predictable interface
              # names (ens18/ens19), so the legacy "eth0"/"eth1" selectors silently
              # match nothing and the addresses never bind. MACs are statically
              # assigned per node in tf/variables.tf.
              [{
                deviceSelector = {
                  hardwareAddr = lower(each.value.mac_address)
                }
                addresses = ["${each.value.ip_address}${var.network_cidr}"]
                routes = [{
                  network = "0.0.0.0/0"
                  gateway = var.network_gateway
                }]
              }],
              # Secondary NIC (Ceph storage network, VLAN 30) - only if configured.
              each.value.ceph_ip_address != null ? [{
                deviceSelector = {
                  hardwareAddr = lower(each.value.ceph_mac_address)
                }
                addresses = ["${each.value.ceph_ip_address}${var.ceph_cidr}"]
                # No routes - isolated L2 storage network
              }] : []
            )
          }
          install = {
            disk  = "/dev/sda"
            image = data.talos_image_factory_urls.this.urls.installer
          }
        }
      })
    ]
  )
}

# Generate talosconfig for CLI access
data "talos_client_configuration" "this" {
  cluster_name         = var.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [for node in var.control_plane_nodes : node.ip_address]
  nodes                = [for node in var.control_plane_nodes : node.ip_address]
}
