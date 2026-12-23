# Key Vault, from the Azure Verified Module.

module "vault" {
  source  = "Azure/avm-res-keyvault-vault/azurerm"
  version = "0.13.2"

  name                     = var.name
  parent_id                = var.resource_group_id
  location                 = var.location
  tenant_id                = var.tenant_id
  tags                     = var.tags
  sku_name                 = "standard"
  purge_protection_enabled = var.purge_protection
  enable_telemetry         = false

  # Protected by Entra ID and Azure RBAC, so an administrator can read the break-glass password from anywhere.
  public_network_access_enabled = true
  network_acls                  = { bypass = "AzureServices", default_action = "Allow" }
}
