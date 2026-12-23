mock_provider "azurerm" {
  mock_resource "azurerm_storage_account" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/stx" }
  }
  mock_resource "azurerm_virtual_network" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v" }
  }
  mock_resource "azurerm_subnet" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/s" }
  }
  mock_resource "azurerm_network_security_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/n" }
  }
  mock_resource "azurerm_nat_gateway" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/natGateways/n" }
  }
  mock_resource "azurerm_public_ip" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/publicIPAddresses/p" }
  }
  mock_resource "azurerm_private_dns_zone" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/z" }
  }
  mock_resource "azurerm_log_analytics_workspace" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.OperationalInsights/workspaces/w" }
  }
}
mock_provider "random" {}

variables {
  environments_path = "../../tests/fixtures/environments"
}

run "everything_on" {
  variables { environment = "full" }

  assert {
    condition     = azurerm_storage_account.profiles[0].account_replication_type == "ZRS" && azurerm_storage_account.profiles[0].public_network_access == "Disabled"
    error_message = "Profiles must be zone-redundant and private."
  }
  assert {
    condition     = length(azurerm_private_endpoint.files) == 1 && length(azurerm_nat_gateway.avd) == 1 && length(azurerm_log_analytics_workspace.avd) == 1
    error_message = "Private endpoint, NAT gateway and monitoring must be created."
  }
}

run "everything_off" {
  variables { environment = "small" }

  assert {
    condition = alltrue([
      length(azurerm_storage_account.profiles) == 0,
      length(azurerm_private_endpoint.files) == 0,
      length(azurerm_nat_gateway.avd) == 0,
      length(azurerm_log_analytics_workspace.avd) == 0,
      azurerm_subnet.hosts.default_outbound_access_enabled,
    ])
    error_message = "A small environment must create none of the optional resources."
  }
  assert {
    condition     = output.profile_share_path == "" && output.data_collection_rule_id == ""
    error_message = "Outputs of switched-off features must be empty."
  }
}
