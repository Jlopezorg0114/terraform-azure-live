# Managed identity for the app repo's pipeline (python-demo-app): GitHub Actions jobs in environment "prod" sign in as it with OIDC.
# Everything comes from root.hcl and _envcommon/managed-identity.hcl; this
# environment's values come from prod/env.hcl.

include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/managed-identity.hcl"
}
