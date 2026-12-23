# Plans against fake providers. No access to Azure.

mock_provider "azurerm" {}
mock_provider "azapi" {}

run "gallery" {
  command = plan
  variables {
    environment = "images"
    location    = "australiaeast"
    prefix      = "tst"
    azure       = { tenant_id = "x", subscription_id = "x", deploy_client_id = "x", plan_client_id = "x" }
    state       = { resource_group = "rg", storage_account = "st", container = "c" }
  }

  assert {
    condition     = azurerm_resource_group.images.name == "rg-avd-images"
    error_message = "The gallery must be where the environments look for it."
  }
}
