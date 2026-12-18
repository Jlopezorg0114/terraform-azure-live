# The app (user) node pool; its settings are in env.hcl under aks.node_pools.apppool.
# Gated like AKS. Everything comes from root.hcl and
# _envcommon/kubernetes-node-pool.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/kubernetes-node-pool.hcl"
}
