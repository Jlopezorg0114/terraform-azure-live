# -----------------------------------------------------------------------------
# _envcommon/subnet-nsg-association.hcl: attaches a subnet's NSG to it.
#
# The FOLDER NAME is the subnet key: network/nsg-associations/aks attaches
# nsgs/aks to subnets/aks. Until this exists, the NSG protects nothing.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  key     = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.module_source}//modules/subnet-nsg-association?ref=${local.common.module_version}"
}

# Needs BOTH the subnet and its NSG. Mock IDs are full, valid-looking Azure
# IDs, because the module validates the ID format even during plan.
dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/${local.key}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/virtualNetworks/vnet-mock/subnets/snet-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

dependency "nsg" {
  config_path = "${local.env_dir}/network/nsgs/${local.key}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/networkSecurityGroups/nsg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  subnet_id                 = dependency.subnet.outputs.id
  network_security_group_id = dependency.nsg.outputs.id
}
