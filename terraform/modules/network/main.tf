# Virtual network, subnets, network security group and NAT gateway, from Azure Verified Modules.
# Each of them can also be one that is already there. Those are read, and never changed.

locals {
  new_network  = !var.existing.virtual_network.use
  new_hosts    = !var.existing.hosts_subnet.use
  new_endpoint = var.private_endpoint_subnet != null && !var.existing.private_endpoint_subnet.use

  # These belong to the hosts subnet, so they are only needed for a new one.
  new_security_group = local.new_hosts && !var.existing.network_security_group.use
  new_nat_gateway    = local.new_hosts && var.nat_gateway && !var.existing.nat_gateway.use

  virtual_network_id = local.new_network ? module.virtual_network[0].resource_id : var.existing.virtual_network.id
  security_group_id  = local.new_security_group ? module.security_group[0].resource_id : var.existing.network_security_group.id
  nat_gateway = (
    local.new_nat_gateway ? { id = module.nat_gateway[0].resource_id } :
    var.existing.nat_gateway.use ? { id = var.existing.nat_gateway.id } : null
  )
}

# --- Existing ----------------------------------------------------------------------------------

data "azapi_resource" "virtual_network" {
  count = local.new_network ? 0 : 1

  type                   = "Microsoft.Network/virtualNetworks@2024-07-01"
  resource_id            = var.existing.virtual_network.id
  response_export_values = []

  lifecycle {
    postcondition {
      condition     = lower(replace(self.location, " ", "")) == lower(replace(var.location, " ", ""))
      error_message = "The existing virtual network is in ${self.location}. Hosts can only use a network in their own region, ${var.location}."
    }
  }
}

data "azapi_resource" "hosts_subnet" {
  count = local.new_hosts ? 0 : 1

  type                   = "Microsoft.Network/virtualNetworks/subnets@2024-07-01"
  resource_id            = "${var.existing.virtual_network.id}/subnets/${var.existing.hosts_subnet.name}"
  response_export_values = ["properties.delegations", "properties.serviceEndpoints"]

  lifecycle {
    postcondition {
      condition     = length(try(self.output.properties.delegations, [])) == 0
      error_message = "The existing hosts subnet is delegated to another Azure service, so it cannot hold session hosts."
    }

    postcondition {
      condition     = !var.storage_service_endpoint || length([for e in try(self.output.properties.serviceEndpoints, []) : e if startswith(e.service, "Microsoft.Storage")]) > 0
      error_message = "Without private networking, the existing hosts subnet needs the Microsoft.Storage service endpoint to reach the file shares."
    }
  }
}

data "azapi_resource" "endpoint_subnet" {
  count = var.private_endpoint_subnet != null && !local.new_endpoint ? 1 : 0

  type                   = "Microsoft.Network/virtualNetworks/subnets@2024-07-01"
  resource_id            = "${var.existing.virtual_network.id}/subnets/${var.existing.private_endpoint_subnet.name}"
  response_export_values = []
}

# --- New ---------------------------------------------------------------------------------------

# AVD needs no inbound ports. Hosts connect outbound to the service.
module "security_group" {
  source  = "Azure/avm-res-network-networksecuritygroup/azurerm"
  version = "0.7.0"
  count   = local.new_security_group ? 1 : 0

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
  count   = local.new_nat_gateway ? 1 : 0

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
  count   = local.new_network ? 1 : 0

  name             = var.name
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  address_space    = [var.address_space]
  dns_servers      = length(var.dns_servers) == 0 ? null : { dns_servers = var.dns_servers }
  enable_telemetry = false

  # Optional. The hub side of the peering is created by whoever owns the hub.
  peerings = var.hub_vnet_id == "" ? {} : {
    hub = {
      name                               = "to-hub"
      remote_virtual_network_resource_id = var.hub_vnet_id
      allow_forwarded_traffic            = true
    }
  }
}

module "hosts_subnet" {
  source  = "Azure/avm-res-network-virtualnetwork/azurerm//modules/subnet"
  version = "0.23.0"
  count   = local.new_hosts ? 1 : 0

  name                   = "snet-${var.suffix}-hosts"
  parent_id              = local.virtual_network_id
  address_prefixes       = [var.hosts_subnet]
  network_security_group = { id = local.security_group_id }
  nat_gateway            = local.nat_gateway
  route_table            = var.existing.route_table.use ? { id = var.existing.route_table.id } : null
  service_endpoints      = var.storage_service_endpoint ? ["Microsoft.Storage"] : null
  enable_telemetry       = false

  # A NAT gateway or a route table makes outbound explicit. Without either, Azure's default outbound access is used.
  default_outbound_access_enabled = !(var.nat_gateway || var.existing.nat_gateway.use || var.existing.route_table.use)
}

module "endpoint_subnet" {
  source  = "Azure/avm-res-network-virtualnetwork/azurerm//modules/subnet"
  version = "0.23.0"
  count   = local.new_endpoint ? 1 : 0

  name                            = "snet-${var.suffix}-private-endpoints"
  parent_id                       = local.virtual_network_id
  address_prefixes                = [var.private_endpoint_subnet]
  default_outbound_access_enabled = false
  enable_telemetry                = false

  # Azure changes one subnet of a network at a time.
  depends_on = [module.hosts_subnet]
}
