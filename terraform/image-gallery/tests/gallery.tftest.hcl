# Plans against fake providers. No access to Azure.

mock_provider "azurerm" {
  mock_data "azurerm_shared_image_gallery" {
    defaults = { id = "/subscriptions/x/resourceGroups/corp/providers/Microsoft.Compute/galleries/corp" }
  }
  mock_data "azurerm_shared_image" {
    defaults = { os_type = "Windows", hyper_v_generation = "V2", trusted_launch_enabled = true }
  }
}
mock_provider "azapi" {}

variables {
  environment = "images"
  location    = "australiaeast"
  prefix      = "tst"
  azure       = { tenant_id = "x", subscription_id = "x", deploy_client_id = "x", plan_client_id = "x" }
  state       = { resource_group = "rg", storage_account = "st", container = "c" }
}

run "gallery" {
  command = plan
  assert {
    condition     = module.group.name == "rg-avd-images"
    error_message = "The gallery must be where the environments look for it."
  }
}

run "existing_gallery" {
  command = plan
  variables {
    gallery  = { resource_group = "corp", name = "corp", definition = "avd" }
    existing = { resource_group = { use = true }, gallery = { use = true }, image_definition = { use = true } }
  }

  assert {
    condition     = module.group.created == false && output.gallery_id == "/subscriptions/x/resourceGroups/corp/providers/Microsoft.Compute/galleries/corp"
    error_message = "The existing gallery must be used."
  }
}

run "existing_gallery_in_a_new_group_is_refused" {
  command = plan
  variables {
    existing = { gallery = { use = true } }
  }
  expect_failures = [var.existing]
}
