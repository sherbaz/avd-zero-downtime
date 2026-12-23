# One role on one resource, for any number of Entra groups.

resource "azurerm_role_assignment" "group" {
  for_each = toset(var.group_ids)

  scope                = var.scope
  role_definition_name = var.role
  principal_id         = each.value
  principal_type       = "Group"
}
