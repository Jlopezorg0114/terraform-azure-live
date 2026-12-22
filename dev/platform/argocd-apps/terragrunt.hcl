# Helm chart "argocd-apps"; its chart and version are in env.hcl under platform.argocd-apps,
# its settings in values.yaml next to this file. Gated like AKS.
# Everything comes from root.hcl and _envcommon/helm-release.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/helm-release.hcl"
}
