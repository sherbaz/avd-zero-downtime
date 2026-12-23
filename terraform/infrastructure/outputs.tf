# Read by the session-hosts stack.

output "hosts_subnet_id" {
  value = module.network.hosts_subnet_id
}

output "hosts_resource_group" {
  value = module.hosts_group.name
}

output "host_pool_id" {
  value = module.host_pool.id
}

output "key_vault_id" {
  value = local.key_vault_id
}

output "profile_share_path" {
  description = "Empty when FSLogix is switched off."
  value       = local.features.fslogix ? "\\\\${basename(local.profile_storage_id)}.file.core.windows.net\\${var.profiles.share_name}" : ""
}

output "shared_drives" {
  description = "Path of each shared drive, by drive letter. Empty when shared storage is switched off."
  value = !local.features.shared_storage ? {} : {
    for name, share in var.shared_storage.shares : share.drive_letter => "\\\\${basename(local.shared_storage_id)}.file.core.windows.net\\${name}"
  }
}

output "data_collection_rule_id" {
  description = "Empty when monitoring is switched off."
  value       = local.features.monitoring ? module.monitoring[0].data_collection_rule_id : ""
}
