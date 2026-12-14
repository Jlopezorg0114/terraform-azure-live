# -----------------------------------------------------------------------------
# _envcommon/nsg.hcl: the shared recipe for a network security group.
#
# One NSG per subnet; the FOLDER NAME is the subnet key:
#   network/nsgs/aks -> nsg-lopez-dev-eus2-aks
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  key     = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.module_source}//modules/network-security-group?ref=${local.common.module_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "nsg-${local.common.project}-${local.env.environment}-${local.common.region_short}-${local.key}"
  resource_group_name = dependency.resource_group.outputs.name
}
