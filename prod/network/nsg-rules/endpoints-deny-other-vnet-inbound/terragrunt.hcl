# NSG rule; defined in _envcommon/nsg-rule.hcl under this folder's name.
# Everything comes from root.hcl and _envcommon/nsg-rule.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/nsg-rule.hcl"
}
