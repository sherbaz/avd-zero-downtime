# Shared by every environment that uses gallery images.

locals {
  tags = merge({
    workload    = "avd"
    environment = var.environment
    managed-by  = "terraform"
  }, var.tags)
}

module "group" {
  source = "../modules/resource-group"

  name         = var.gallery.resource_group
  use_existing = var.existing.resource_group.use
  location     = var.location
  tags         = local.tags
}

module "gallery" {
  source = "../modules/image-gallery"

  name                    = var.gallery.name
  use_existing            = var.existing.gallery.use
  resource_group_name     = module.group.name
  location                = var.location
  tags                    = local.tags
  definition              = var.gallery.definition
  use_existing_definition = var.existing.image_definition.use
  publisher               = var.prefix
  reader_principal_ids    = var.role_assignments.gallery_readers.create ? var.role_assignments.gallery_readers.principal_ids : []
}

output "gallery_id" {
  value = module.gallery.id
}
