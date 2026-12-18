# -----------------------------------------------------------------------------
# _envcommon/managed-identity.hcl: a user-assigned managed identity, an Azure
# "robot account" with no password.
#
# The FOLDER NAME is its purpose:
#   identities/aks        -> id-lopez-dev-eus2-aks (AKS control plane)
#   identities/github-app -> id-lopez-dev-eus2-github-app (the app repo's
#                            pipeline: push images, deploy to AKS)
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  key     = basename(get_terragrunt_dir())

  # Which identities trust an outside workload (OIDC, no secret), by folder
  # name. github-app: the app repo's GitHub Actions jobs, ONLY when they run
  # in the GitHub environment named like this environment (dev or prod).
  federated_credentials = {
    github-app = {
      "github-${local.env.environment}" = {
        issuer  = "https://token.actions.githubusercontent.com"
        subject = "${local.common.app_repo_oidc_subject_prefix}:environment:${local.env.environment}"
      }
    }
  }
}

terraform {
  source = "${local.common.module_source}//modules/managed-identity?ref=${local.common.module_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  mock_outputs = {
    name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                = "id-${local.common.project}-${local.env.environment}-${local.common.region_short}-${local.key}"
  resource_group_name = dependency.resource_group.outputs.name

  federated_credentials = lookup(local.federated_credentials, local.key, {})
}
