# Subnet for the AKS nodes. Values: env.hcl subnets["aks"].
# Everything comes from root.hcl and _envcommon/subnet.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/subnet.hcl"
}
