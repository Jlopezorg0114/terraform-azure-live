# -----------------------------------------------------------------------------
# _envcommon/kubernetes-node-pool.hcl: one extra node pool in the AKS cluster.
#
# The FOLDER NAME picks the pool from env.hcl's aks.node_pools map, e.g.
# aks-node-pools/apppool. The cluster's default pool is the SYSTEM pool
# (Kubernetes' own pods only); apps run on these USER pools.
#
# Same rule and guards as AKS (see kubernetes-cluster.hcl): planned freely,
# applied or destroyed only with --feature deploy_aks=true.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  name    = basename(get_terragrunt_dir())
  pool    = local.env.aks.node_pools[local.name]
}

feature "deploy_aks" {
  default = false
}

exclude {
  if                   = !feature.deploy_aks.value
  actions              = ["apply", "destroy"]
  exclude_dependencies = false
}

terraform {
  source = "${local.common.module_source}//modules/kubernetes-node-pool?ref=${local.common.module_version}"

  before_hook "block_until_presentation" {
    commands = ["apply", "destroy"]
    execute  = ["sh", "-c", "echo 'BLOCKED: AKS node pools are not applied until the presentation. Re-run with --feature deploy_aks=true only when you mean it.' >&2; exit 1"]
    if       = !feature.deploy_aks.value
  }
}

# The pool is added to the cluster, so the cluster must exist first (and, on
# destroy, the pool is removed before the cluster).
dependency "aks" {
  config_path = "${local.env_dir}/aks"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.ContainerService/managedClusters/aks-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

# Same subnet as the cluster's system pool.
dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/aks"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/virtualNetworks/vnet-mock/subnets/snet-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                  = local.name
  kubernetes_cluster_id = dependency.aks.outputs.id
  subnet_id             = dependency.subnet.outputs.id
  mode                  = "User"
  vm_size               = local.pool.vm_size
  node_count            = local.pool.node_count
  os_disk_size_gb       = local.pool.os_disk_size_gb
  os_disk_type          = "Managed"
  priority              = local.pool.priority
  eviction_policy       = try(local.pool.eviction_policy, "Delete")
  spot_max_price        = try(local.pool.spot_max_price, -1)

  # Optional, per pool in env.hcl: where pods may go. A label is matched by a
  # pod's nodeSelector; a taint keeps pods off unless they tolerate it.
  node_labels = try(local.pool.node_labels, {})
  node_taints = try(local.pool.node_taints, [])
}
