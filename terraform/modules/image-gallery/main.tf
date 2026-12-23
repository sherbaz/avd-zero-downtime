# One gallery, one image definition, many versions. From the Azure Verified Module.

module "gallery" {
  source  = "Azure/avm-res-compute-gallery/azurerm"
  version = "0.3.0"

  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  description         = "Patched Azure Virtual Desktop images"
  tags                = var.tags
  enable_telemetry    = false

  shared_image_definitions = {
    avd = {
      name                   = var.definition
      os_type                = "Windows"
      hyper_v_generation     = "V2"
      trusted_launch_enabled = true
      tags                   = var.tags
      identifier             = { publisher = var.publisher, offer = "avd", sku = var.definition }
    }
  }

  # Lets environments in other subscriptions create hosts from these images.
  role_assignments = {
    for id in var.reader_principal_ids : id => { role_definition_id_or_name = "Reader", principal_id = id }
  }
}
