# One gallery, one image definition, many versions. A new gallery comes from the Azure Verified Module.

module "gallery" {
  source  = "Azure/avm-res-compute-gallery/azurerm"
  version = "0.3.0"
  count   = var.use_existing ? 0 : 1

  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "Patched Azure Virtual Desktop images"
  tags                = var.tags
  enable_telemetry    = false
}

data "azurerm_shared_image_gallery" "existing" {
  count = var.use_existing ? 1 : 0

  name                = var.name
  resource_group_name = var.resource_group_name
}

locals {
  gallery_id = var.use_existing ? data.azurerm_shared_image_gallery.existing[0].id : module.gallery[0].resource_id
}

# Local code, because the verified module can add an image definition only to a gallery that it creates itself.
resource "azurerm_shared_image" "avd" {
  count = var.use_existing_definition ? 0 : 1

  name                   = var.definition
  gallery_name           = basename(local.gallery_id)
  resource_group_name    = var.resource_group_name
  location               = var.location
  os_type                = "Windows"
  hyper_v_generation     = "V2"
  trusted_launch_enabled = true
  tags                   = var.tags

  identifier {
    publisher = var.publisher
    offer     = "avd"
    sku       = var.definition
  }
}

data "azurerm_shared_image" "existing" {
  count = var.use_existing_definition ? 1 : 0

  name                = var.definition
  gallery_name        = var.name
  resource_group_name = var.resource_group_name

  lifecycle {
    postcondition {
      condition     = self.os_type == "Windows" && self.hyper_v_generation == "V2" && self.trusted_launch_enabled
      error_message = "The existing image definition must be for Windows, generation V2, with trusted launch."
    }
  }
}

# Lets environments in other subscriptions create hosts from these images.
resource "azurerm_role_assignment" "reader" {
  for_each = toset(var.reader_principal_ids)

  scope                = local.gallery_id
  role_definition_name = "Reader"
  principal_id         = each.value
}
