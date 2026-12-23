# FSLogix profiles. They live outside the hosts, which is what makes hosts replaceable.

resource "random_string" "storage" {
  length  = 6
  upper   = false
  special = false
}

locals {
  storage_name = coalesce(
    local.s.fslogix.storage_account_name,
    "st${local.s.prefix}${local.s.environment}${random_string.storage.result}"
  )
}

resource "azurerm_storage_account" "profiles" {
  count = local.s.features.fslogix ? 1 : 0

  name                = local.storage_name
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location

  account_kind             = "FileStorage"
  account_tier             = "Premium"
  account_replication_type = local.s.features.zone_redundant ? "ZRS" : "LRS"

  # Users sign in to the share with Entra ID Kerberos, never with an account key.
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  min_tls_version                 = "TLS1_2"
  public_network_access           = local.s.features.private_networking ? "Disabled" : "Enabled"

  # Without private networking, only the hosts' own subnet can reach the share.
  network_rules {
    default_action             = "Deny"
    bypass                     = ["AzureServices"]
    virtual_network_subnet_ids = local.s.features.private_networking ? [] : [azurerm_subnet.hosts.id]
  }

  azure_files_authentication {
    directory_type = "AADKERB"
  }

  share_properties {
    retention_policy {
      days = local.s.fslogix.soft_delete_days
    }

    smb {
      versions                        = ["SMB3.1.1"]
      authentication_types            = ["Kerberos"]
      kerberos_ticket_encryption_type = ["AES-256"]
      channel_encryption_type         = ["AES-256-GCM"]
    }
  }

  tags = local.s.tags
}

resource "azurerm_storage_share" "profiles" {
  count = local.s.features.fslogix ? 1 : 0

  name               = local.s.names.profile_share
  storage_account_id = azurerm_storage_account.profiles[0].id
  quota              = local.s.fslogix.share_quota_gb
  enabled_protocol   = "SMB"
}

resource "azurerm_role_assignment" "profile_users" {
  count = local.s.features.fslogix && local.s.users_group_object_id != "" ? 1 : 0

  scope                = azurerm_storage_account.profiles[0].id
  role_definition_name = "Storage File Data SMB Share Contributor"
  principal_id         = local.s.users_group_object_id
  principal_type       = "Group"
}

resource "azurerm_private_dns_zone" "files" {
  count = local.s.features.fslogix && local.s.features.private_networking ? 1 : 0

  name                = "privatelink.file.core.windows.net"
  resource_group_name = azurerm_resource_group.platform.name
  tags                = local.s.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "files" {
  count = local.s.features.fslogix && local.s.features.private_networking ? 1 : 0

  name                = "link-${local.s.names.vnet}"
  private_dns_zone_id = azurerm_private_dns_zone.files[0].id
  virtual_network_id  = azurerm_virtual_network.avd.id
  tags                = local.s.tags
}

resource "azurerm_private_endpoint" "files" {
  count = local.s.features.fslogix && local.s.features.private_networking ? 1 : 0

  name                = "pe-${local.storage_name}-file"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  subnet_id           = azurerm_subnet.private_endpoints[0].id
  tags                = local.s.tags

  private_service_connection {
    name                           = "files"
    private_connection_resource_id = azurerm_storage_account.profiles[0].id
    subresource_names              = ["file"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "files"
    private_dns_zone_ids = [azurerm_private_dns_zone.files[0].id]
  }
}
