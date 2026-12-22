# -----------------------------------------------------------------------------
# prod/env.hcl: values for the PRODUCTION environment only.
#
# Same keys as dev/env.hcl, with prod's values.
# -----------------------------------------------------------------------------

locals {
  environment = "prod"

  # The VNet's address range. Must NOT overlap the other environment
  # (10.10.0.0/16), so the two networks could be connected later.
  vnet_address_space = ["10.20.0.0/16"]

  # Subnets, carved out of the VNet range. The key ("aks", "endpoints") is
  # the folder name under network/subnets/, network/nsgs/ and the
  # association folders, so the shared recipes know which entry to use.
  subnets = {
    # AKS nodes. With Azure CNI Overlay, pods use a separate private range,
    # so /24 (251 usable addresses) is plenty for nodes.
    aks = {
      address_prefixes  = ["10.20.1.0/24"]
      service_endpoints = []
    }

    # Private connections to Azure services (later). Storage service
    # endpoint on, so a storage account can be locked to this subnet.
    endpoints = {
      address_prefixes  = ["10.20.2.0/24"]
      service_endpoints = ["Microsoft.Storage"]
    }
  }

  # The OTHER environment's range. The "block-other-environment" route drops
  # traffic to it, so this environment can never reach the other one.
  other_environment_address_space = "10.10.0.0/16"

  # AKS (Kubernetes) settings. AKS is planned but NOT applied until the
  # presentation (see _envcommon/kubernetes-cluster.hcl).
  aks = {
    # MAJOR.MINOR; Azure fills in the newest patch. 1.36 is eastus2's default.
    kubernetes_version = "1.36"

    # SYSTEM pool (Kubernetes' own pods only). Arm64, 2 vCPU / 4 GiB.
    node_vm_size    = "Standard_D2pls_v7"
    node_count      = 1
    os_disk_size_gb = 30

    # USER pool for the apps. Prod uses Regular (never evicted) VMs and 2
    # nodes, so the app survives one node going away. Not deployed yet.
    node_pools = {
      apppool = {
        vm_size         = "Standard_D2pls_v7" # Arm64: images must be linux/arm64
        node_count      = 2
        os_disk_size_gb = 30
        priority        = "Regular"
      }
    }
  }

  # Phase 2 platform charts run in dev only (see dev/env.hcl).
  platform = {}
}
