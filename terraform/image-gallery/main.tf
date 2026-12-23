# Shared by every environment: one gallery, one image definition, many versions.

resource "azurerm_resource_group" "images" {
  name     = local.s.image.gallery_resource_group
  location = local.s.location
  tags     = local.s.tags
}

resource "azurerm_shared_image_gallery" "avd" {
  name                = local.s.image.gallery_name
  resource_group_name = azurerm_resource_group.images.name
  location            = azurerm_resource_group.images.location
  description         = "Patched Azure Virtual Desktop images"
  tags                = local.s.tags
}

resource "azurerm_shared_image" "avd" {
  name                     = local.s.image.definition
  gallery_name             = azurerm_shared_image_gallery.avd.name
  resource_group_name      = azurerm_resource_group.images.name
  location                 = azurerm_resource_group.images.location
  os_type                  = "Windows"
  hyper_v_generation       = "V2"
  trusted_launch_supported = true
  tags                     = local.s.tags

  identifier {
    publisher = local.s.prefix
    offer     = "avd"
    sku       = local.s.image.definition
  }
}

# Lets environments in other subscriptions create hosts from these images.
resource "azurerm_role_assignment" "readers" {
  for_each = toset(local.s.image.reader_principal_ids)

  scope                = azurerm_shared_image_gallery.avd.id
  role_definition_name = "Reader"
  principal_id         = each.value
  principal_type       = "ServicePrincipal"
}

output "image_definition_id" {
  value = azurerm_shared_image.avd.id
}
