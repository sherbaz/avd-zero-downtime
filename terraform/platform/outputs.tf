output "hosts_subnet_id" {
  value = azurerm_subnet.hosts.id
}

output "profile_share_path" {
  description = "Empty when FSLogix is switched off."
  value       = local.s.features.fslogix ? "\\\\${azurerm_storage_account.profiles[0].name}.file.core.windows.net\\${local.s.names.profile_share}" : ""
}

output "log_analytics_id" {
  value = local.s.features.monitoring ? azurerm_log_analytics_workspace.avd[0].id : ""
}

output "log_analytics_customer_id" {
  value = local.s.features.monitoring ? azurerm_log_analytics_workspace.avd[0].workspace_id : ""
}

output "data_collection_rule_id" {
  value = local.s.features.monitoring ? azurerm_monitor_data_collection_rule.hosts[0].id : ""
}
