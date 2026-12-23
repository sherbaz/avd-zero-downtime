# A resource group: a new one, or one that is already there.

resource "azurerm_resource_group" "new" {
  count = var.use_existing ? 0 : 1

  name     = var.name
  location = var.location
  tags     = var.tags
}

# Fails in the plan when the group does not exist.
data "azurerm_resource_group" "existing" {
  count = var.use_existing ? 1 : 0

  name = var.name
}
