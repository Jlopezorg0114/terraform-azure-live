# -----------------------------------------------------------------------------
# _envcommon/managed-identity.hcl: a user-assigned managed identity, an Azure
# "robot account" with no password.
#
# The FOLDER NAME is its purpose: identities/aks -> id-lopez-dev-eus2-aks
# (the identity AKS's control plane uses to manage networking).
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  key     = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.module_source}//modules/managed-identity?ref=${local.common.module_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "id-${local.common.project}-${local.env.environment}-${local.common.region_short}-${local.key}"
  resource_group_name = dependency.resource_group.outputs.name
}
