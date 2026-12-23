output "workspace_id" {
  value = local.workspace_id
}

output "data_collection_rule_id" {
  value = module.host_rule.resource_id
}

output "workspace_created" {
  value = !var.use_existing
}
