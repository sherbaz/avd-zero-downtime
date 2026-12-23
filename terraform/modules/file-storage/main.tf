# File shares outside the hosts, for FSLogix profiles and for shared data. This is what makes hosts replaceable.
# The account and the private endpoint come from Azure Verified Modules.

module "account" {
  source  = "Azure/avm-res-storage-storageaccount/azurerm"
  version = "0.11.2"

  name             = var.name
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  enable_telemetry = false

  # account_sku_name decides. The other two keep the module's own checks consistent.
  account_kind             = "FileStorage"
  account_sku_name         = var.zone_redundant ? "Premium_ZRS" : "Premium_LRS"
  account_tier             = "Premium"
  account_replication_type = var.zone_redundant ? "ZRS" : "LRS"

  # Users sign in to the share with Entra ID Kerberos, never with an account key.
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  min_tls_version                 = "TLS1_2"
  public_network_access_enabled   = !var.private_networking

  # Without private networking, only the hosts' own subnet can reach the share.
  network_rules = {
    default_action             = "Deny"
    bypass                     = ["AzureServices"]
    virtual_network_subnet_ids = var.private_networking ? [] : [var.hosts_subnet_id]
  }

  azure_files_authentication = { directory_type = "AADKERB" }

  file_service_properties = {
    share_retention_policy = { enabled = true, days = var.soft_delete_days }
    smb = {
      versions                        = ["SMB3.1.1"]
      authentication_types            = ["Kerberos"]
      kerberos_ticket_encryption_type = ["AES-256"]
      channel_encryption_types        = ["AES-256-GCM"]
    }
  }

  shares = {
    for name, quota_gb in var.shares : name => {
      name             = name
      quota            = quota_gb
      enabled_protocol = "SMB"
    }
  }
}

module "private_endpoint" {
  source  = "Azure/avm-res-network-privateendpoint/azurerm"
  version = "0.3.1"
  count   = var.private_networking ? 1 : 0

  name                            = "pe-${var.name}-file"
  network_interface_name          = "nic-${var.name}-file"
  parent_id                       = var.resource_group_id
  location                        = var.location
  tags                            = var.tags
  subnet_resource_id              = var.endpoint_subnet_id
  private_connection_resource_id  = module.account.resource_id
  private_service_connection_name = "files"
  subresource_names               = ["file"]
  private_dns_zone_group_name     = "files"
  private_dns_zone_resource_ids   = [var.private_dns_zone_id]
  enable_telemetry                = false
}
