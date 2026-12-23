# The workspace that lists the desktop in the user's client: a new one from the Azure Verified Module, or an existing one.

module "workspace" {
  source  = "Azure/avm-res-desktopvirtualization-workspace/azurerm"
  version = "0.4.0"
  count   = var.existing_id == null ? 1 : 0

  location         = var.location
  enable_telemetry = false

  virtual_desktop_workspace_name                = var.name
  virtual_desktop_workspace_resource_group_name = var.resource_group_name
  virtual_desktop_workspace_friendly_name       = var.friendly_name
  virtual_desktop_workspace_tags                = var.tags
}

# The verified module does not link application groups.
resource "azurerm_virtual_desktop_workspace_application_group_association" "groups" {
  for_each = var.application_group_ids

  workspace_id         = var.existing_id == null ? module.workspace[0].resource_id : var.existing_id
  application_group_id = each.value
}
