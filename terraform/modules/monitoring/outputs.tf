output "workspace_id" {
  value = module.workspace.resource_id
}

output "data_collection_rule_id" {
  value = module.host_rule.resource_id
}
