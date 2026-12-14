# Role assignment; defined in _envcommon/role-assignment.hcl under this folder's name. Gated like AKS.
# Everything comes from root.hcl and _envcommon/role-assignment.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/role-assignment.hcl"
}
