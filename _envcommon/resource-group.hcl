# -----------------------------------------------------------------------------
# _envcommon/resource-group.hcl: the shared recipe for an environment's
# resource group. Written ONCE, used by dev and prod.
#
# A component includes it like this:
#   include "envcommon" {
#     path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/resource-group.hcl"
#   }
# -----------------------------------------------------------------------------

locals {
  common = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env    = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

# Which module, at which exact version. "//modules/resource-group" is the
# folder inside the repo; "?ref=v0.0.1" is the git tag.
terraform {
  source = "${local.common.module_source}//modules/resource-group?ref=${local.common.module_version}"
}

# Naming convention: <type>-<project>-<environment>-<region>
#   dev:  rg-lopez-dev-eus2
#   prod: rg-lopez-prod-eus2
# location and tags come from root.hcl.
inputs = {
  name = "rg-${local.common.project}-${local.env.environment}-${local.common.region_short}"
}
