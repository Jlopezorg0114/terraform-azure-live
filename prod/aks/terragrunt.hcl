# The environment's AKS cluster. PLAN ONLY until the presentation.
# Everything comes from root.hcl and _envcommon/kubernetes-cluster.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/kubernetes-cluster.hcl"
}
