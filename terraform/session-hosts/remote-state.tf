data "terraform_remote_state" "platform" {
  backend = "azurerm"

  config = {
    resource_group_name  = local.s.state.resource_group
    storage_account_name = local.s.state.storage_account
    container_name       = local.s.state.container
    key                  = "${var.environment}/platform.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  platform = data.terraform_remote_state.platform.outputs
}
