# The desktop that users see, and who may use it. From the Azure Verified Module.

module "application_group" {
  source  = "Azure/avm-res-desktopvirtualization-applicationgroup/azurerm"
  version = "0.4.0"

  location         = var.location
  enable_telemetry = false

  virtual_desktop_application_group_name                         = var.name
  virtual_desktop_application_group_resource_group_name          = var.resource_group_name
  virtual_desktop_application_group_type                         = "Desktop"
  virtual_desktop_application_group_host_pool_id                 = var.host_pool_id
  virtual_desktop_application_group_friendly_name                = "Desktop"
  virtual_desktop_application_group_default_desktop_display_name = "Desktop"
  virtual_desktop_application_group_tags                         = var.tags

  role_assignments = var.users_group_object_id == "" ? {} : {
    users = {
      role_definition_id_or_name = "Desktop Virtualization User"
      principal_id               = var.users_group_object_id
    }
  }
}
