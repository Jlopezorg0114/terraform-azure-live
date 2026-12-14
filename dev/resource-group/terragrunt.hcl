# -----------------------------------------------------------------------------
# The environment's resource group: the folder in Azure that holds all of
# this environment's resources.
#
# Everything comes from the two includes:
#   root      -> state storage, provider, location, tags
#   envcommon -> which module (resource-group @ v0.0.1) and the name
# This file adds nothing of its own: dev and prod differ only in env.hcl.
# -----------------------------------------------------------------------------

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/resource-group.hcl"
}
