output "assigned" {
  description = "Groups and users that got the role from this code."
  value       = concat(keys(azurerm_role_assignment.group), keys(azurerm_role_assignment.user))
}
