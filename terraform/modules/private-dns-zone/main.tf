# Private DNS zone for file shares, from the Azure Verified Module.

module "zone" {
  source  = "Azure/avm-res-network-privatednszone/azurerm"
  version = "0.6.0"

  domain_name      = "privatelink.file.core.windows.net"
  parent_id        = var.resource_group_id
  tags             = var.tags
  enable_telemetry = false

  virtual_network_links = {
    hosts = { name = "link-hosts", virtual_network_id = var.virtual_network_id }
  }
}
