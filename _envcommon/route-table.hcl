# -----------------------------------------------------------------------------
# _envcommon/route-table.hcl: the shared recipe for the environment's route
# table (shared by both subnets).
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${local.common.module_source}//modules/route-table?ref=${local.common.module_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "rt-${local.common.project}-${local.env.environment}-${local.common.region_short}"
  resource_group_name = dependency.resource_group.outputs.name
}
