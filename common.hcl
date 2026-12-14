# -----------------------------------------------------------------------------
# common.hcl: values shared by EVERY environment (dev and prod).
#
# Read by root.hcl and by the _envcommon recipes with:
#   read_terragrunt_config(find_in_parent_folders("common.hcl"))
# Change a value here and every component picks it up.
# -----------------------------------------------------------------------------

locals {
  # Short project name, used in resource names: rg-lopez-dev-eus2
  project = "lopez"

  # Region for everything, and its short form for names.
  location     = "eastus2"
  region_short = "eus2"

  # Where the reusable modules live, and WHICH VERSION to use.
  # Every component uses exactly this release, never the latest code on main.
  # To upgrade: release a new module version, change it here (or per
  # environment in env.hcl), and review the plan.
  module_source  = "git::https://github.com/jlopezorg0114/terraform-azure-modules.git"
  module_version = "v0.0.1"

  # Terraform state storage, created once by bootstrap/bootstrap-state.sh.
  state_resource_group  = "rg-tfstate"
  state_storage_account = "stlopeztfstate001"

  # Tags added to every resource (modules also add managed_by = "terraform").
  tags = {
    project = "azure-platform"
    repo    = "terraform-azure-live"
  }
}
