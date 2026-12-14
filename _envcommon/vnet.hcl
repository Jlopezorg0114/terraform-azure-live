# -----------------------------------------------------------------------------
# _envcommon/vnet.hcl: the shared recipe for an environment's virtual network.
# Used by dev/network/vnet and prod/network/vnet.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl")) # e.g. /.../terraform-azure-live/dev
}

terraform {
  source = "${local.common.module_source}//modules/virtual-network?ref=${local.common.module_version}"
}

# The VNet lives in the environment's resource group. Terragrunt builds the
# resource group first, and passes its real name in here.
dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  # Placeholder so validate/plan work before the resource group exists.
  # NEVER allowed during apply: apply always waits for the real output.
  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "vnet-${local.common.project}-${local.env.environment}-${local.common.region_short}"
  resource_group_name = dependency.resource_group.outputs.name
  address_space       = local.env.vnet_address_space
}
