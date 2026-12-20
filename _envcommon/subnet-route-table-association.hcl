# -----------------------------------------------------------------------------
# _envcommon/subnet-route-table-association.hcl: attaches the environment's
# route table to a subnet.
#
# The FOLDER NAME is the subnet key: network/route-table-associations/aks.
# Both subnets share one route table.
#
# ORDER: runs only after the NSG association of the SAME subnet. Both change
# the subnet, and Azure allows one subnet change at a time: in parallel, one
# was cancelled ("CanceledAndSupersededDueToAnotherOperation"), or, worse,
# the later write silently dropped the route table. One after the other,
# each change sees the other's result.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  key     = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.module_source}//modules/subnet-route-table-association?ref=${local.common.module_version}"
}

dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/${local.key}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/virtualNetworks/vnet-mock/subnets/snet-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

dependency "route_table" {
  config_path = "${local.env_dir}/network/route-table"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Network/routeTables/rt-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

# Ordering only (no outputs are read).
dependencies {
  paths = ["${local.env_dir}/network/nsg-associations/${local.key}"]
}

inputs = {
  subnet_id      = dependency.subnet.outputs.id
  route_table_id = dependency.route_table.outputs.id
}
