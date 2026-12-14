# -----------------------------------------------------------------------------
# _envcommon/container-registry.hcl: the environment's container registry
# (ACR), where the app's Docker images are stored.
#
# ACR names must be globally unique, 5-50 letters/digits, NO dashes:
#   acrlopezdeveus2 / acrlopezprodeus2
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
}

terraform {
  source = "${local.common.module_source}//modules/container-registry?ref=${local.common.module_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "acr${local.common.project}${local.env.environment}${local.common.region_short}"
  resource_group_name = dependency.resource_group.outputs.name

  # Basic (~$5/month) is enough for learning. Public access stays on because
  # GitHub's runners push images over the internet; sign-in is still required
  # (admin user and anonymous pull are turned off by the module).
  sku = "Basic"
}
