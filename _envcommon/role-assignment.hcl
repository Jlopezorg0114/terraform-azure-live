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

    # --- The app pipeline's identity (python-demo-app, Section 9) ----------
    # Push images to this environment's registry (push includes pull).
    "github-app-acr-push" = {
      role             = "AcrPush"
      scope_unit       = "acr"
      scope_output     = "id"
      principal_unit   = "identities/github-app"
      principal_output = "principal_id"
      requires_aks     = false
      description      = "The app pipeline pushes images to the environment's registry."
    }
    # PROD ONLY: read images from the DEV registry, to promote one to prod
    # by digest without rebuilding. Read-only (pull), nothing else in dev.
    "github-app-acr-pull-dev" = {
      role = "AcrPull"
      # Built from the naming convention instead of reading dev's state: the
      # prod pipeline may only read prod's state (environment isolation).
      # The dev registry must exist before this is applied.
      scope_id         = "/subscriptions/${get_env("ARM_SUBSCRIPTION_ID")}/resourceGroups/rg-${local.common.project}-dev-${local.common.region_short}/providers/Microsoft.ContainerRegistry/registries/acr${local.common.project}dev${local.common.region_short}"
      scope_unit       = null
      scope_output     = null
      principal_unit   = "identities/github-app"
      principal_output = "principal_id"
      requires_aks     = false
      description      = "The prod app pipeline reads the tested image from the dev registry, to promote it."
    }
    # Get the cluster's connection details (kubeconfig). Grants no rights
    # inside Kubernetes by itself.
    "github-app-aks-user" = {
      role             = "Azure Kubernetes Service Cluster User Role"
      scope_unit       = "aks"
      scope_output     = "id"
      principal_unit   = "identities/github-app"
      principal_output = "principal_id"
      requires_aks     = true
      description      = "The app pipeline gets the cluster's connection details."
    }
    # Create/update Deployments, Services, ConfigMaps... in the "default"
    # namespace ONLY. (No built-in AKS role below Cluster Admin may create
    # namespaces, so the app uses the namespace every cluster has.)
    "github-app-aks-writer" = {
      role             = "Azure Kubernetes Service RBAC Writer"
      scope_unit       = "aks"
      scope_output     = "id"
      scope_suffix     = "/namespaces/default"
      principal_unit   = "identities/github-app"
      principal_output = "principal_id"
      requires_aks     = true
      description      = "The app pipeline deploys to the default namespace only."
    }

    # --- A person: read-only look inside the cluster (kubectl get ...) -----
    # Being Owner is not enough: this cluster uses Azure RBAC for Kubernetes,
    # where looking at pods/nodes needs a Kubernetes role. Reader can see
    # pods, services, nodes, logs; it can't change anything or read Secrets.
    # WHO comes from the GitHub environment variable AKS_READER_PRINCIPAL_ID
    # (passed in by the pipeline), so the person's ID is not in this public repo.
    "user-aks-reader" = {
      role           = "Azure Kubernetes Service RBAC Reader"
      scope_unit     = "aks"
      scope_output   = "id"
      principal_unit = null
      principal_env  = "AKS_READER_PRINCIPAL_ID"
      principal_type = "User"
      requires_aks   = true
      description    = "A person views the cluster read-only (kubectl get)."
    }

    # --- Phase 2: Kubernetes admin (ArgoCD, Prometheus, Loki, Grafana) -------
    # The student: full admin INSIDE the cluster (all namespaces, nodes,
    # Secrets, port-forward to the dashboards). The teacher asked for admin
    # access across everything; in Azure the student is already Owner, but
    # Owner gives no rights inside a cluster that uses Azure RBAC for
    # Kubernetes. Same object ID as user-aks-reader (GitHub variable).
    "user-aks-cluster-admin" = {
      role           = "Azure Kubernetes Service RBAC Cluster Admin"
      scope_unit     = "aks"
      scope_output   = "id"
      principal_unit = null
      principal_env  = "AKS_READER_PRINCIPAL_ID"
      principal_type = "User"
      requires_aks   = true
      description    = "The student administers the cluster (Phase 2)."
    }
    # The infra pipeline ITSELF: Terraform's Helm provider installs ArgoCD,
    # which adds CRDs, namespaces and cluster roles. Only Cluster Admin can.
    # WHO: the GitHub variable INFRA_PRINCIPAL_ID (set by oidc-setup.sh).
    "infra-aks-cluster-admin" = {
      role           = "Azure Kubernetes Service RBAC Cluster Admin"
      scope_unit     = "aks"
      scope_output   = "id"
      principal_unit = null
      principal_env  = "INFRA_PRINCIPAL_ID"
      principal_type = "ServicePrincipal"
      requires_aks   = true
      description    = "The infra pipeline installs Helm charts (ArgoCD) into the cluster."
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

# WHERE: read from another unit's outputs, unless the entry gives a fixed
# scope_id (then this dependency is switched off).
dependency "scope" {
  enabled     = try(local.a.scope_id, null) == null
  config_path = "${local.env_dir}/${coalesce(local.a.scope_unit, "unused")}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-mock/providers/Microsoft.Mock/mocks/mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

# WHO: read from another unit's outputs, unless the entry names an
# environment variable instead (then this dependency is switched off).
dependency "principal" {
  enabled     = try(local.a.principal_env, null) == null
  config_path = "${local.env_dir}/${coalesce(local.a.principal_unit, "unused")}"

  mock_outputs = {
    principal_id               = "00000000-0000-0000-0000-000000000000"
    kubelet_identity_object_id = "00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  scope                = try(local.a.scope_id, null) != null ? local.a.scope_id : "${dependency.scope.outputs[local.a.scope_output]}${try(local.a.scope_suffix, "")}"
  role_definition_name = local.a.role
  principal_id         = try(local.a.principal_env, null) != null ? get_env(local.a.principal_env, "") : dependency.principal.outputs[local.a.principal_output]
  principal_type       = try(local.a.principal_type, "ServicePrincipal") # Managed identities are service principals
  description          = local.a.description
}
