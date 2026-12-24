# The shared image gallery and the image build. Leave it off while every environment uses marketplace images.

environment = "images"

# Off until the setup script has prepared Azure. The pipeline skips an environment that is off.
enabled = false

# Filled in by bootstrap/Initialize-Environment.ps1. None of it is secret. With -HideIds it stays CHANGE-ME here.
azure = {
  tenant_id        = "CHANGE-ME"
  subscription_id  = "CHANGE-ME"
  deploy_client_id = "CHANGE-ME"
  plan_client_id   = "CHANGE-ME"
}

state = {
  resource_group  = "rg-avd-tfstate"
  storage_account = "CHANGE-ME"
  container       = "tfstate-images"

  # Set these to true when you made them yourself. The setup script then leaves their settings alone.
  use_existing_resource_group  = false
  use_existing_storage_account = false
}

# Use what is already there, under the names in the gallery setting of config/common.tfvars.
existing = {
  resource_group   = { use = false }
  gallery          = { use = false }
  image_definition = { use = false }
}

# Set create to false for a role that you assign yourself.
role_assignments = {
  # What the pipeline needs. Assigned by the setup script.
  pipeline_identities = { create = true }

  # Object IDs of deploy identities in other subscriptions that create hosts from these images.
  gallery_readers = { create = true, principal_ids = [] }
}

image_build = {
  publisher                = "MicrosoftWindowsDesktop"
  offer                    = "windows-11"
  sku                      = "win11-25h2-avd"
  vm_size                  = "Standard_D4as_v5"
  replication_storage_type = "Standard_ZRS"
}
