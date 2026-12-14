# Attaches the route table to subnets/endpoints.
# Everything comes from root.hcl and _envcommon/subnet-route-table-association.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/subnet-route-table-association.hcl"
}
