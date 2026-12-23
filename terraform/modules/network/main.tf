# Virtual network, subnets, network security group and NAT gateway, from Azure Verified Modules.

# AVD needs no inbound ports. Hosts connect outbound to the service.
module "security_group" {
  source  = "Azure/avm-res-network-networksecuritygroup/azurerm"
  version = "0.7.0"

  name             = "nsg-${var.suffix}-hosts"
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  enable_telemetry = false

  security_rules = {
    deny_between_hosts = {
      name                       = "deny-inbound-between-hosts"
      priority                   = 4000
      direction                  = "Inbound"
      access                     = "Deny"
      protocol                   = "*"
      source_port_range          = "*"
      destination_port_range     = "*"
      source_address_prefix      = var.hosts_subnet
      destination_address_prefix = var.hosts_subnet
    }
  }
}

# StandardV2 is zone-redundant, so losing a zone does not cut outbound access.
module "nat_gateway" {
  source  = "Azure/avm-res-network-natgateway/azurerm"
  version = "0.4.0"
  count   = var.nat_gateway ? 1 : 0

  name             = "ng-${var.suffix}"
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  sku_name         = "StandardV2"
  zones            = ["1", "2", "3"]
  enable_telemetry = false

  public_ips = {
    outbound = { name = "pip-${var.suffix}-nat" }
  }
  public_ip_configuration = {
    outbound = { sku = "StandardV2", zones = ["1", "2", "3"], inherit_tags = true }
  }
}

module "virtual_network" {
  source  = "Azure/avm-res-network-virtualnetwork/azurerm"
  version = "0.23.0"

  name             = var.name
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  address_space    = [var.address_space]
  dns_servers      = length(var.dns_servers) == 0 ? null : { dns_servers = var.dns_servers }
  enable_telemetry = false

  subnets = merge(
    {
      hosts = {
        name                   = "snet-hosts"
        address_prefixes       = [var.hosts_subnet]
        network_security_group = { id = module.security_group.resource_id }
        nat_gateway            = var.nat_gateway ? { id = module.nat_gateway[0].resource_id } : null
        service_endpoints      = var.storage_service_endpoint ? ["Microsoft.Storage"] : null

        # With a NAT gateway, outbound is explicit. Without one, Azure's default outbound access is used.
        default_outbound_access_enabled = !var.nat_gateway
      }
    },
    var.private_endpoint_subnet == null ? {} : {
      private_endpoints = {
        name                            = "snet-private-endpoints"
        address_prefixes                = [var.private_endpoint_subnet]
        network_security_group          = null
        nat_gateway                     = null
        service_endpoints               = null
        default_outbound_access_enabled = false
      }
    }
  )

  # Optional. The hub side of the peering is created by whoever owns the hub.
  peerings = var.hub_vnet_id == "" ? {} : {
    hub = {
      name                               = "to-hub"
      remote_virtual_network_resource_id = var.hub_vnet_id
      allow_forwarded_traffic            = true
    }
  }
}
