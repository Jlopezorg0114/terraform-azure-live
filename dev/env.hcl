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

    # 2 vCPU / 4 GiB, ~$59/month per node. Chosen because this subscription
    # has 0 quota for the cheaper B-series v2, and 10 vCPUs for this family.
    node_vm_size = "Standard_D2als_v7"
    node_count   = 1
  }
}
