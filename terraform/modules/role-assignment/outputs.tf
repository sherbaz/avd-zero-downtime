output "assigned" {
  description = "Groups that got the role from this code."
  value       = keys(azurerm_role_assignment.group)
}
