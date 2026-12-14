# -----------------------------------------------------------------------------
# prod/env.hcl: values for the PRODUCTION environment only.
#
# Same keys as dev/env.hcl, with prod's values.
# -----------------------------------------------------------------------------

locals {
  environment = "prod"

  # The VNet's address range. Must NOT overlap dev (10.10.0.0/16).
  vnet_address_space = ["10.20.0.0/16"]
}
