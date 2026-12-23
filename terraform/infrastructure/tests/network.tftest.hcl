# What the network module refuses about an existing network. Plans against fake providers. No access to Azure.

mock_provider "azapi" {
  mock_data "azapi_resource" {
    defaults = {
      location = "australiaeast"
      output   = { properties = { delegations = [], serviceEndpoints = [] } }
    }
  }
}

variables {
  name                     = "vnet"
  suffix                   = "tst"
  resource_group_id        = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/rg"
  location                 = "australiaeast"
  tags                     = {}
  address_space            = "10.0.0.0/22"
  hosts_subnet             = "10.0.0.0/23"
  private_endpoint_subnet  = null
  dns_servers              = []
  hub_vnet_id              = ""
  nat_gateway              = true
  storage_service_endpoint = false
  existing = {
    virtual_network         = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/corp" }
    hosts_subnet            = { use = true, name = "hosts" }
    private_endpoint_subnet = { use = false, name = "" }
    network_security_group  = { use = false, id = "" }
    nat_gateway             = { use = false, id = "" }
    route_table             = { use = false, id = "" }
  }
}

run "existing_network_and_subnet" {
  command = plan
  module { source = "../modules/network" }

  assert {
    condition     = length(output.created) == 0
    error_message = "An existing subnet needs nothing new, not even a NAT gateway."
  }
}

run "network_in_another_region_is_refused" {
  command = plan
  module { source = "../modules/network" }
  variables { location = "westeurope" }
  expect_failures = [data.azapi_resource.virtual_network]
}

run "subnet_of_another_service_is_refused" {
  command = plan
  module { source = "../modules/network" }
  override_data {
    target = data.azapi_resource.hosts_subnet
    values = { output = { properties = { delegations = [{ name = "sql" }], serviceEndpoints = [] } } }
  }
  expect_failures = [data.azapi_resource.hosts_subnet]
}

run "subnet_without_a_way_to_storage_is_refused" {
  command = plan
  module { source = "../modules/network" }
  variables { storage_service_endpoint = true }
  expect_failures = [data.azapi_resource.hosts_subnet]
}

run "subnet_with_a_storage_endpoint" {
  command = plan
  module { source = "../modules/network" }
  variables { storage_service_endpoint = true }
  override_data {
    target = data.azapi_resource.hosts_subnet
    values = { output = { properties = { delegations = [], serviceEndpoints = [{ service = "Microsoft.Storage" }] } } }
  }

  assert {
    condition     = length(output.created) == 0
    error_message = "A subnet with the endpoint must be accepted."
  }
}
