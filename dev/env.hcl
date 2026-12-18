# -----------------------------------------------------------------------------
# dev/env.hcl: values for the DEVELOPMENT environment only.
#
# Every component under dev/ reads this file (via root.hcl and the
# _envcommon recipes). prod/env.hcl has the same keys with prod's values.
# -----------------------------------------------------------------------------

locals {
  environment = "dev"

  # The VNet's address range. Must NOT overlap the other environment
  # (10.20.0.0/16), so the two networks could be connected later.
  vnet_address_space = ["10.10.0.0/16"]

  # Subnets, carved out of the VNet range. The key ("aks", "endpoints") is
  # the folder name under network/subnets/, network/nsgs/ and the
  # association folders, so the shared recipes know which entry to use.
  subnets = {
    # AKS nodes. With Azure CNI Overlay, pods use a separate private range,
    # so /24 (251 usable addresses) is plenty for nodes.
    aks = {
      address_prefixes  = ["10.10.1.0/24"]
      service_endpoints = []
    }

    # Private connections to Azure services (later). Storage service
    # endpoint on, so a storage account can be locked to this subnet.
    endpoints = {
      address_prefixes  = ["10.10.2.0/24"]
      service_endpoints = ["Microsoft.Storage"]
    }
  }

  # The OTHER environment's range. The "block-other-environment" route drops
  # traffic to it, so this environment can never reach the other one.
  other_environment_address_space = "10.20.0.0/16"

  # AKS (Kubernetes) settings. AKS is planned but NOT applied until the
  # presentation (see _envcommon/kubernetes-cluster.hcl).
  aks = {
    # MAJOR.MINOR; Azure fills in the newest patch. 1.36 is eastus2's default.
    kubernetes_version = "1.36"

    # SYSTEM pool (Kubernetes' own pods only). Low-cost presentation spec:
    # Arm64, 2 vCPU / 4 GiB, ~$0.087/hour. The spec named Standard_D2pls_v5,
    # but that size is not offered to this subscription (quota 0); v7 is the
    # same shape and the subscription has 10 vCPUs for it.
    node_vm_size    = "Standard_D2pls_v7"
    node_count      = 1
    os_disk_size_gb = 30

    # USER pools for the apps; the key is the pool name (= the folder name in
    # aks-node-pools/). Spot: ~80% cheaper, but Azure can evict the node at
    # any time (then the pool stays at 0 nodes until scaled back up).
    # Spot uses the region's Low-priority vCPU quota (3 here).
    node_pools = {
      apppool = {
        vm_size         = "Standard_D2pls_v7" # Arm64: images must be linux/arm64
        node_count      = 1
        os_disk_size_gb = 30
        priority        = "Spot"
        eviction_policy = "Delete" # An evicted node is deleted, nothing left to pay for
        spot_max_price  = -1       # Never more than the on-demand price
      }
    }
  }
}
