# -----------------------------------------------------------------------------
# dev/env.hcl: values for the DEVELOPMENT environment only.
#
# Every component under dev/ reads this file (via root.hcl and the
# _envcommon recipes). prod/env.hcl has the same keys with prod's values.
# -----------------------------------------------------------------------------

locals {
  environment = "dev"

  # The VNet's address range. Must NOT overlap prod (10.20.0.0/16), so the
  # two networks could be connected later.
  vnet_address_space = ["10.10.0.0/16"]
}
