# The environment's virtual network.
# Everything comes from root.hcl and _envcommon/vnet.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/vnet.hcl"
}
