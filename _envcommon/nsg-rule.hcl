# -----------------------------------------------------------------------------
# _envcommon/nsg-rule.hcl: the shared recipe for NSG rules.
#
# All rules are defined ONCE here (they're the same in dev and prod). The
# component's FOLDER NAME picks the rule, e.g. network/nsg-rules/
# aks-allow-web-inbound uses rules["aks-allow-web-inbound"].
#
# Reminder: lower priority number = checked first; first match wins.
# Azure's built-in rules (65000+) already allow traffic inside the VNet and
# from Azure's load balancer, and deny everything else from the internet.
# -----------------------------------------------------------------------------

locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  rules = {
    # Let users reach the app through AKS's public load balancer.
    "aks-allow-web-inbound" = {
      nsg                          = "aks"
      name                         = "allow-web-inbound"
      priority                     = 100
      direction                    = "Inbound"
      access                       = "Allow"
      protocol                     = "Tcp"
      source_address_prefixes      = ["Internet"]
      destination_address_prefixes = ["*"]
      destination_port_ranges      = ["80", "443"]
      description                  = "Users reach the app through the AKS load balancer (HTTP/HTTPS)."
    }

    # Private endpoints only need HTTPS, and only from inside the VNet...
    "endpoints-allow-https-from-vnet" = {
      nsg                          = "endpoints"
      name                         = "allow-https-from-vnet"
      priority                     = 100
      direction                    = "Inbound"
      access                       = "Allow"
      protocol                     = "Tcp"
      source_address_prefixes      = ["VirtualNetwork"]
      destination_address_prefixes = ["VirtualNetwork"]
      destination_port_ranges      = ["443"]
      description                  = "Resources in the VNet reach private endpoints over HTTPS."
    }

    # ...so everything else from inside the VNet is denied (least privilege).
    # Without this, Azure's built-in rule 65000 would allow ALL VNet traffic.
    "endpoints-deny-other-vnet-inbound" = {
      nsg                          = "endpoints"
      name                         = "deny-other-vnet-inbound"
      priority                     = 4000
      direction                    = "Inbound"
      access                       = "Deny"
      protocol                     = "*"
      source_address_prefixes      = ["VirtualNetwork"]
      destination_address_prefixes = ["VirtualNetwork"]
      destination_port_ranges      = ["*"]
      description                  = "Block all other traffic from the VNet to the endpoints subnet."
    }
  }

  rule = local.rules[basename(get_terragrunt_dir())]
}

terraform {
  source = "${local.common.module_source}//modules/network-security-rule?ref=${local.common.module_version}"
}

# A rule belongs to an NSG, so the NSG must exist first.
dependency "nsg" {
  config_path = "${local.env_dir}/network/nsgs/${local.rule.nsg}"

  mock_outputs = {
    name                = "nsg-mock"
    resource_group_name = "rg-mock"
  }
  mock_outputs_allowed_terraform_commands = ["validate", "plan"]
}

inputs = {
  name                         = local.rule.name
  network_security_group_name  = dependency.nsg.outputs.name
  resource_group_name          = dependency.nsg.outputs.resource_group_name
  priority                     = local.rule.priority
  direction                    = local.rule.direction
  access                       = local.rule.access
  protocol                     = local.rule.protocol
  source_address_prefixes      = local.rule.source_address_prefixes
  destination_address_prefixes = local.rule.destination_address_prefixes
  destination_port_ranges      = local.rule.destination_port_ranges
  description                  = local.rule.description
}
