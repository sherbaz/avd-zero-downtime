resource "azurerm_resource_group" "platform" {
  name     = local.s.names.platform_rg
  location = local.s.location
  tags     = local.s.tags
}

resource "azurerm_virtual_network" "avd" {
  name                = local.s.names.vnet
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  address_space       = [local.s.network.address_space]
  dns_servers         = local.s.network.dns_servers
  tags                = local.s.tags
}

resource "azurerm_subnet" "hosts" {
  name                 = "snet-hosts"
  resource_group_name  = azurerm_resource_group.platform.name
  virtual_network_name = azurerm_virtual_network.avd.name
  address_prefixes     = [local.s.network.hosts_subnet]

  # With a NAT gateway, outbound is explicit. Without one (lab), Azure's default outbound access is used.
  default_outbound_access_enabled = !local.s.features.nat_gateway

  dynamic "service_endpoint" {
    for_each = local.s.features.fslogix && !local.s.features.private_networking ? ["Microsoft.Storage"] : []

    content {
      service = service_endpoint.value
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  count = local.s.features.private_networking ? 1 : 0

  name                            = "snet-private-endpoints"
  resource_group_name             = azurerm_resource_group.platform.name
  virtual_network_name            = azurerm_virtual_network.avd.name
  address_prefixes                = [local.s.network.private_endpoint_subnet]
  default_outbound_access_enabled = false
}

# AVD needs no inbound ports. Hosts connect outbound to the service.
resource "azurerm_network_security_group" "hosts" {
  name                = "nsg-${local.s.prefix}-${local.s.environment}-hosts"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  tags                = local.s.tags

  security_rule {
    name                       = "deny-inbound-between-hosts"
    description                = "Stops one session host from reaching another."
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = local.s.network.hosts_subnet
    destination_address_prefix = local.s.network.hosts_subnet
  }
}

resource "azurerm_subnet_network_security_group_association" "hosts" {
  subnet_id                 = azurerm_subnet.hosts.id
  network_security_group_id = azurerm_network_security_group.hosts.id
}

# StandardV2 is zone-redundant, so losing a zone does not cut outbound access.
resource "azurerm_public_ip" "nat" {
  count = local.s.features.nat_gateway ? 1 : 0

  name                = "pip-${local.s.prefix}-${local.s.environment}-nat"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  allocation_method   = "Static"
  sku                 = "StandardV2"
  zones               = ["1", "2", "3"]
  tags                = local.s.tags
}

resource "azurerm_nat_gateway" "avd" {
  count = local.s.features.nat_gateway ? 1 : 0

  name                = "ng-${local.s.prefix}-${local.s.environment}"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  sku_name            = "StandardV2"
  tags                = local.s.tags
}

resource "azurerm_nat_gateway_public_ip_association" "avd" {
  count = local.s.features.nat_gateway ? 1 : 0

  nat_gateway_id       = azurerm_nat_gateway.avd[0].id
  public_ip_address_id = azurerm_public_ip.nat[0].id
}

resource "azurerm_subnet_nat_gateway_association" "hosts" {
  count = local.s.features.nat_gateway ? 1 : 0

  subnet_id      = azurerm_subnet.hosts.id
  nat_gateway_id = azurerm_nat_gateway.avd[0].id

  depends_on = [azurerm_nat_gateway_public_ip_association.avd]
}

# Optional. The hub side of the peering is created by whoever owns the hub.
resource "azurerm_virtual_network_peering" "hub" {
  count = local.s.network.hub_vnet_id == "" ? 0 : 1

  name                      = "to-hub"
  resource_group_name       = azurerm_resource_group.platform.name
  virtual_network_name      = azurerm_virtual_network.avd.name
  remote_virtual_network_id = local.s.network.hub_vnet_id
  allow_forwarded_traffic   = true
}
