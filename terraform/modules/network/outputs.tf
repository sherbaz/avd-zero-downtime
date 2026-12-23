output "virtual_network_id" {
  value = local.virtual_network_id
}

output "hosts_subnet_id" {
  value = local.new_hosts ? module.hosts_subnet[0].resource_id : data.azapi_resource.hosts_subnet[0].resource_id
}

output "private_endpoint_subnet_id" {
  value = (
    var.private_endpoint_subnet == null ? null :
    local.new_endpoint ? module.endpoint_subnet[0].resource_id : data.azapi_resource.endpoint_subnet[0].resource_id
  )
}

output "created" {
  description = "The parts that this module made."
  value = compact([
    length(module.virtual_network) > 0 ? "virtual_network" : "",
    length(module.hosts_subnet) > 0 ? "hosts_subnet" : "",
    length(module.endpoint_subnet) > 0 ? "endpoint_subnet" : "",
    length(module.security_group) > 0 ? "security_group" : "",
    length(module.nat_gateway) > 0 ? "nat_gateway" : "",
  ])
}
