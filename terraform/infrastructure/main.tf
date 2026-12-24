# Everything around the session hosts. Each component is one module under ../modules.

# A resource under "existing" in config/ is used as it is. See ../../docs/existing.md.

locals {
  # Accounts that this stack creates. An existing account keeps its own network settings.
  new_storage = {
    profiles = local.features.fslogix && !var.existing.profile_storage.use
    shared   = local.features.shared_storage && !var.existing.shared_storage.use
  }
  any_new_storage  = anytrue(values(local.new_storage))
  private_endpoint = local.any_new_storage && local.features.private_networking
}

module "platform_group" {
  source = "../modules/resource-group"

  name         = local.names.platform_rg
  use_existing = var.existing.platform_resource_group.use
  location     = var.location
  tags         = local.tags
}

module "avd_group" {
  source = "../modules/resource-group"

  name         = local.names.core_rg
  use_existing = var.existing.avd_resource_group.use
  location     = var.location
  tags         = local.tags
}

module "hosts_group" {
  source = "../modules/resource-group"

  name         = local.names.hosts_rg
  use_existing = var.existing.hosts_resource_group.use
  location     = var.location
  tags         = local.tags
}

resource "random_string" "unique" {
  length  = 6
  upper   = false
  special = false
}

# --- Platform ----------------------------------------------------------------------------------

module "network" {
  source = "../modules/network"

  name                     = local.names.vnet
  suffix                   = local.suffix
  resource_group_id        = module.platform_group.id
  location                 = var.location
  tags                     = local.tags
  address_space            = var.network.address_space
  hosts_subnet             = var.network.hosts_subnet
  private_endpoint_subnet  = local.private_endpoint ? var.network.private_endpoint_subnet : null
  dns_servers              = var.network.dns_servers
  hub_vnet_id              = var.network.hub_vnet_id
  nat_gateway              = local.features.nat_gateway
  storage_service_endpoint = local.any_new_storage && !local.features.private_networking
  existing                 = var.existing
}

module "monitoring" {
  source = "../modules/monitoring"
  count  = local.features.monitoring ? 1 : 0

  workspace_name        = local.names.log_analytics
  use_existing          = var.existing.log_analytics_workspace.use
  existing_workspace_id = var.existing.log_analytics_workspace.id
  rule_name             = "microsoft-avdi-${local.suffix}"
  resource_group_id     = module.platform_group.id
  location              = var.location
  tags                  = local.tags
}

module "private_dns_zone" {
  source = "../modules/private-dns-zone"
  count  = local.private_endpoint && !var.existing.private_dns_zone.use ? 1 : 0

  resource_group_id  = module.platform_group.id
  virtual_network_id = module.network.virtual_network_id
  tags               = local.tags
}

locals {
  private_dns_zone_id = (
    !local.private_endpoint ? null :
    var.existing.private_dns_zone.use ? var.existing.private_dns_zone.id : module.private_dns_zone[0].id
  )
}

# FSLogix profiles.
module "profile_storage" {
  source = "../modules/file-storage"
  count  = local.new_storage.profiles ? 1 : 0

  name                = coalesce(var.profiles.storage_account_name, "st${var.prefix}${var.environment}${random_string.unique.result}")
  resource_group_id   = module.platform_group.id
  location            = var.location
  tags                = local.tags
  shares              = { (var.profiles.share_name) = var.profiles.share_quota_gb }
  soft_delete_days    = var.profiles.soft_delete_days
  zone_redundant      = local.features.zone_redundant
  private_networking  = local.features.private_networking
  hosts_subnet_id     = module.network.hosts_subnet_id
  endpoint_subnet_id  = module.network.private_endpoint_subnet_id
  private_dns_zone_id = local.private_dns_zone_id
}

# Data that must outlast the hosts. Every user gets the shares as drives.
module "shared_storage" {
  source = "../modules/file-storage"
  count  = local.new_storage.shared ? 1 : 0

  name                = coalesce(var.shared_storage.storage_account_name, "st${var.prefix}${var.environment}sh${random_string.unique.result}")
  resource_group_id   = module.platform_group.id
  location            = var.location
  tags                = local.tags
  shares              = { for name, share in var.shared_storage.shares : name => share.quota_gb }
  soft_delete_days    = var.shared_storage.soft_delete_days
  zone_redundant      = local.features.zone_redundant
  private_networking  = local.features.private_networking
  hosts_subnet_id     = module.network.hosts_subnet_id
  endpoint_subnet_id  = module.network.private_endpoint_subnet_id
  private_dns_zone_id = local.private_dns_zone_id
}

locals {
  profile_storage_id = !local.features.fslogix ? "" : local.new_storage.profiles ? module.profile_storage[0].id : var.existing.profile_storage.id
  shared_storage_id  = !local.features.shared_storage ? "" : local.new_storage.shared ? module.shared_storage[0].id : var.existing.shared_storage.id
}

# --- Azure Virtual Desktop ---------------------------------------------------------------------

module "host_pool" {
  source = "../modules/host-pool"

  name                = local.names.host_pool
  resource_group_name = module.avd_group.name
  location            = var.location
  tags                = local.tags
  max_sessions        = var.hosts.max_sessions
  time_zone           = var.hosts.time_zone
  single_sign_on      = local.features.single_sign_on
  log_analytics       = local.features.monitoring ? { workspace_id = module.monitoring[0].workspace_id } : null
}

module "application_group" {
  source = "../modules/application-group"

  name                = local.names.app_group
  resource_group_name = module.avd_group.name
  location            = var.location
  tags                = local.tags
  host_pool_id        = module.host_pool.id
}

module "workspace" {
  source = "../modules/workspace"

  existing_id           = var.existing.avd_workspace.use ? var.existing.avd_workspace.id : null
  name                  = local.names.workspace
  friendly_name         = "${upper(var.prefix)} ${var.environment}"
  resource_group_name   = module.avd_group.name
  location              = var.location
  tags                  = local.tags
  application_group_ids = { desktop = module.application_group.id }
}

module "scaling_plan" {
  source = "../modules/scaling-plan"
  count  = local.features.scaling_plan ? 1 : 0

  name                = local.names.scaling_plan
  resource_group_name = module.avd_group.name
  location            = var.location
  tags                = local.tags
  host_pool_id        = module.host_pool.id
  exclusion_tag       = local.names.exclusion_tag
  schedule            = var.scaling
}

# --- Shared by the hosts -----------------------------------------------------------------------

# Holds the local administrator password of every host.
module "key_vault" {
  source = "../modules/key-vault"
  count  = var.existing.key_vault.use ? 0 : 1

  name              = "kv-${local.suffix}-${substr(random_string.unique.result, 0, 5)}"
  resource_group_id = module.avd_group.id
  location          = var.location
  tenant_id         = var.azure.tenant_id
  tags              = local.tags
  purge_protection  = !var.allow_destroy
}

locals {
  key_vault_id = var.existing.key_vault.use ? var.existing.key_vault.id : module.key_vault[0].id
}

# --- Role assignments --------------------------------------------------------------------------

locals {
  # A role belongs in this list only if the resource exists in this environment. Each entry can be switched off or
  # given to other groups under role_assignments in config/.
  roles = merge(
    {
      desktop_users     = { role = "Desktop Virtualization User", scope = module.application_group.id }
      session_operators = { role = "Desktop Virtualization User Session Operator", scope = module.host_pool.id }
      password_readers  = { role = "Key Vault Secrets User", scope = local.key_vault_id }
    },

    # Entra-joined hosts need this role before a user can sign in to Windows. In an existing group there may be other
    # machines, so there the session-hosts stack assigns it on each host instead.
    var.existing.hosts_resource_group.use ? {} : {
      vm_user_login  = { role = "Virtual Machine User Login", scope = module.hosts_group.id }
      vm_admin_login = { role = "Virtual Machine Administrator Login", scope = module.hosts_group.id }
    },
    local.features.fslogix ? {
      profile_users  = { role = "Storage File Data SMB Share Contributor", scope = local.profile_storage_id }
      profile_admins = { role = "Storage File Data SMB Share Elevated Contributor", scope = local.profile_storage_id }
    } : {},
    local.features.shared_storage ? {
      shared_storage_users  = { role = "Storage File Data SMB Share Contributor", scope = local.shared_storage_id }
      shared_storage_admins = { role = "Storage File Data SMB Share Elevated Contributor", scope = local.shared_storage_id }
    } : {},
  )
}

module "role" {
  source   = "../modules/role-assignment"
  for_each = local.roles

  scope     = each.value.scope
  role      = each.value.role
  group_ids = local.role_groups[each.key]
  user_ids  = local.role_users[each.key]
}
