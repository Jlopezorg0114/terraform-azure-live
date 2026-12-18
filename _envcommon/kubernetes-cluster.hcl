# -----------------------------------------------------------------------------
# _envcommon/kubernetes-cluster.hcl: the environment's AKS cluster.
#
# RULE: AKS may be written and PLANNED, but is NOT APPLIED until the
# presentation (cost). Two guards enforce this:
#   1. exclude: "run --all apply" skips this unit (shown as "Excluded").
#   2. before_hook: applying this unit on its own fails with a clear error.
# Plan is always allowed. To deploy on purpose, add: --feature deploy_aks=true
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  name    = "aks-${local.common.project}-${local.env.environment}-${local.common.region_short}"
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
  source = "${local.common.module_source}//modules/kubernetes-cluster?ref=${local.common.module_version}"

  before_hook "block_until_presentation" {
    commands = ["apply", "destroy"]
    execute  = ["sh", "-c", "echo 'BLOCKED: AKS is not applied until the presentation. Re-run with --feature deploy_aks=true only when you mean it.' >&2; exit 1"]
    if       = !feature.deploy_aks.value
  }
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/aks"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/virtualNetworks/vnet-mock/subnets/snet-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

dependency "identity" {
  config_path = "${local.env_dir}/identities/aks"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

# Order only (no outputs used): the subnet must be fully set up, and AKS's
# identity must already have its network permissions, BEFORE the cluster is
# created. Otherwise creation fails, or AKS uses the wrong route table/NSG.
dependencies {
  paths = [
    "${local.env_dir}/network/nsg-associations/aks",
    "${local.env_dir}/network/route-table-associations/aks",
    "${local.env_dir}/role-assignments/aks-network-contributor-subnet",
    "${local.env_dir}/role-assignments/aks-network-contributor-route-table",
  ]
}

inputs = {
  name                = local.name
  dns_prefix          = local.name
  resource_group_name = dependency.resource_group.outputs.name
  kubernetes_version  = local.env.aks.kubernetes_version
  subnet_id           = dependency.subnet.outputs.id
  identity_id         = dependency.identity.outputs.id
  node_vm_size        = local.env.aks.node_vm_size
  node_count          = local.env.aks.node_count
  os_disk_size_gb     = local.env.aks.os_disk_size_gb
  os_disk_type        = "Managed"

  # The default pool is SYSTEM-ONLY (taint CriticalAddonsOnly=true:NoSchedule):
  # apps run on the user pools in aks-node-pools/ (kubernetes-node-pool.hcl).
  only_critical_addons_enabled = true
}
