# Shared by every environment that uses gallery images.

locals {
  tags = merge({
    workload    = "avd"
    environment = var.environment
    managed-by  = "terraform"
  }, var.tags)
}

resource "azurerm_resource_group" "images" {
  name     = var.gallery.resource_group
  location = var.location
  tags     = local.tags
}

module "gallery" {
  source = "../modules/image-gallery"

  name                 = var.gallery.name
  resource_group_name  = azurerm_resource_group.images.name
  location             = var.location
  tags                 = local.tags
  definition           = var.gallery.definition
  publisher            = var.prefix
  reader_principal_ids = var.gallery_reader_principal_ids
}

output "gallery_id" {
  value = module.gallery.id
}
