# -----------------------------------------------------------------------------
# _envcommon/role-assignment.hcl: gives ONE identity ONE role on ONE resource.
#
# All assignments are defined once here; the FOLDER NAME picks one, e.g.
# role-assignments/aks-network-contributor-subnet. Each entry says:
#   scope_unit / scope_output         -> WHERE (the resource's ID)
#   principal_unit / principal_output -> WHO  (the identity's object ID)
#   role                              -> WHAT they may do
# Scopes are as small as possible (one subnet, one route table, one
# registry), never the whole resource group or subscription.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  assignments = {
    # AKS's identity must join its nodes and load balancer to the subnet.
    "aks-network-contributor-subnet" = {
      role             = "Network Contributor"
      scope_unit       = "network/subnets/aks"
      scope_output     = "id"
      principal_unit   = "identities/aks"
      principal_output = "principal_id"
      requires_aks     = false
      description      = "AKS control plane manages networking in its subnet."
    }

    # We bring our own route table, so AKS must be allowed to use it.
    "aks-network-contributor-route-table" = {
      role             = "Network Contributor"
      scope_unit       = "network/route-table"
      scope_output     = "id"
      principal_unit   = "identities/aks"
      principal_output = "principal_id"
      requires_aks     = false
      description      = "AKS control plane uses the environment's route table."
    }

    # The nodes' identity (the "kubelet identity", created BY AKS) may
    # download images from the registry, and nothing more.
    "aks-kubelet-acr-pull" = {
      role             = "AcrPull"
      scope_unit       = "acr"
      scope_output     = "id"
      principal_unit   = "aks"
      principal_output = "kubelet_identity_object_id"
      requires_aks     = true
      description      = "AKS nodes pull images from the environment's registry."
    }
  }

  a = local.assignments[basename(get_terragrunt_dir())]
}

terraform {
  source = "${local.common.module_source}//modules/role-assignment?ref=${local.common.module_version}"
}

# The AcrPull assignment needs AKS to exist, so it follows the same
# "not until the presentation" rule as AKS (see kubernetes-cluster.hcl).
feature "deploy_aks" {
  default = false
}

exclude {
  if                   = local.a.requires_aks && !feature.deploy_aks.value
  actions              = ["apply", "destroy"]
  exclude_dependencies = false
}

dependency "scope" {
  config_path = "${local.env_dir}/${local.a.scope_unit}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Mock/mocks/mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

dependency "principal" {
  config_path = "${local.env_dir}/${local.a.principal_unit}"

  mock_outputs = {
    principal_id               = "00000000-0000-0000-0000-000000000000"
    kubelet_identity_object_id = "00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  scope                = dependency.scope.outputs[local.a.scope_output]
  role_definition_name = local.a.role
  principal_id         = dependency.principal.outputs[local.a.principal_output]
  principal_type       = "ServicePrincipal" # Managed identities are service principals
  description          = local.a.description
}
