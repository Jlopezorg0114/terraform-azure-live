# -----------------------------------------------------------------------------
# _envcommon/subnet.hcl: the shared recipe for a subnet.
#
# The component's FOLDER NAME picks the subnet: network/subnets/aks uses
# env.hcl's subnets["aks"]. So every subnet component file is identical.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  key    = basename(get_terragrunt_dir()) # "aks" or "endpoints"
  subnet = local.env.subnets[local.key]   # Fails clearly if env.hcl has no such subnet
}

terraform {
  source = "${local.common.module_source}//modules/subnet?ref=${local.common.module_version}"
}

# A subnet is carved out of a VNet, so the VNet must exist first. Its outputs
# give both the VNet's name and its resource group.
dependency "vnet" {
  config_path = "${local.env_dir}/network/vnet"

  mock_outputs = {
    name                = "vnet-mock"
    resource_group_name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                 = "snet-${local.key}"
  resource_group_name  = dependency.vnet.outputs.resource_group_name
  virtual_network_name = dependency.vnet.outputs.name
  address_prefixes     = local.subnet.address_prefixes
  service_endpoints    = local.subnet.service_endpoints
}
