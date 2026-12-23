output "id" {
  value = var.use_existing ? data.azurerm_resource_group.existing[0].id : azurerm_resource_group.new[0].id
}

output "name" {
  value = var.use_existing ? data.azurerm_resource_group.existing[0].name : azurerm_resource_group.new[0].name
}

output "created" {
  value = !var.use_existing
}
