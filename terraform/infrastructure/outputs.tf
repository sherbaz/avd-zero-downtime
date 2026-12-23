# Read by the session-hosts stack.

output "hosts_subnet_id" {
  value = module.network.hosts_subnet_id
}

output "hosts_resource_group" {
  value = azurerm_resource_group.hosts.name
}

output "host_pool_id" {
  value = module.host_pool.id
}

output "key_vault_id" {
  value = module.key_vault.id
}

output "profile_share_path" {
  description = "Empty when FSLogix is switched off."
  value       = local.features.fslogix ? module.profile_storage[0].share_path : ""
}

output "data_collection_rule_id" {
  description = "Empty when monitoring is switched off."
  value       = local.features.monitoring ? module.monitoring[0].data_collection_rule_id : ""
}
