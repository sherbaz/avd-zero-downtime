output "virtual_network_id" {
  value = module.virtual_network.resource_id
}

output "hosts_subnet_id" {
  value = module.virtual_network.subnets["hosts"].resource_id
}

output "private_endpoint_subnet_id" {
  value = var.private_endpoint_subnet == null ? null : module.virtual_network.subnets["private_endpoints"].resource_id
}
