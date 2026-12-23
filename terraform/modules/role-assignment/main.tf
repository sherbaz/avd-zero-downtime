# One role on one resource, for any number of Entra groups and users.

resource "azurerm_role_assignment" "group" {
  for_each = toset(var.group_ids)

  scope                = var.scope
  role_definition_name = var.role
  principal_id         = each.value
  principal_type       = "Group"
}

resource "azurerm_role_assignment" "user" {
  for_each = toset(var.user_ids)

  scope                = var.scope
  role_definition_name = var.role
  principal_id         = each.value
  principal_type       = "User"
}
