# -----------------------------------------------------------------------------
# _envcommon/route.hcl: the shared recipe for custom routes.
#
# Routes are defined ONCE here; the FOLDER NAME picks one, e.g.
# network/routes/default-to-internet. The most specific route (longest
# prefix) wins, so /16 beats 0.0.0.0/0 for the other environment's range.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  routes = {
    # All other traffic leaves through Azure's internet connection. This is
    # Azure's default, written explicitly so it's visible and reviewable.
    # (AKS with outbound type "loadBalancer" requires 0.0.0.0/0 -> Internet.)
    "default-to-internet" = {
      address_prefix = "0.0.0.0/0"
      next_hop_type  = "Internet"
    }

    # Drop all traffic to the other environment's range (dev can't reach
    # prod, prod can't reach dev), even if the networks are connected later.
    "block-other-environment" = {
      address_prefix = local.env.other_environment_address_space
      next_hop_type  = "None"
    }
  }

  key   = basename(get_terragrunt_dir())
  route = local.routes[local.key]
}

terraform {
  source = "${local.common.module_source}//modules/route?ref=${local.common.module_version}"
}

# A route belongs to a route table, so the table must exist first.
dependency "route_table" {
  config_path = "${local.env_dir}/network/route-table"

  mock_outputs = {
    name                = "rt-mock"
    resource_group_name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = local.key
  route_table_name    = dependency.route_table.outputs.name
  resource_group_name = dependency.route_table.outputs.resource_group_name
  address_prefix      = local.route.address_prefix
  next_hop_type       = local.route.next_hop_type
}
