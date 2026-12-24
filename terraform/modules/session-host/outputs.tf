output "vm_id" {
  value = azurerm_windows_virtual_machine.host.id
}

output "password_secret_id" {
  value = azapi_resource_action.store_password.resource_id
}

output "login_groups" {
  value = { for role, login in module.login : role => login.assigned }
}

output "entra_joined" {
  value = length(azurerm_virtual_machine_extension.entra_join) == 1
}

output "setup" {
  description = "What the setup script on the host was told, except for the registration token."
  value       = { for p in azurerm_virtual_machine_run_command.register.parameter : p.name => p.value }
}
