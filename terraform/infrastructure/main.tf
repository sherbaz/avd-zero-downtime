# Everything around the session hosts. Each component is one module under ../modules.

resource "azurerm_resource_group" "platform" {
  name     = local.names.platform_rg
  location = var.location
  tags     = local.tags
}

resource "azurerm_resource_group" "core" {
  name     = local.names.core_rg
  location = var.location
  tags     = local.tags
}

# Session hosts get their own group, so the user sign-in role below covers new hosts automatically.
resource "azurerm_resource_group" "hosts" {
  name     = local.names.hosts_rg
  location = var.location
  tags     = local.tags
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
  resource_group_id        = azurerm_resource_group.platform.id
  location                 = var.location
  tags                     = local.tags
  address_space            = var.network.address_space
  hosts_subnet             = var.network.hosts_subnet
  private_endpoint_subnet  = local.features.private_networking ? var.network.private_endpoint_subnet : null
  dns_servers              = var.network.dns_servers
  hub_vnet_id              = var.network.hub_vnet_id
  nat_gateway              = local.features.nat_gateway
  storage_service_endpoint = local.features.fslogix && !local.features.private_networking
}

module "monitoring" {
  source = "../modules/monitoring"
  count  = local.features.monitoring ? 1 : 0

  workspace_name    = local.names.log_analytics
  rule_name         = "microsoft-avdi-${local.suffix}"
  resource_group_id = azurerm_resource_group.platform.id
  location          = var.location
  tags              = local.tags
}

module "profile_storage" {
  source = "../modules/profile-storage"
  count  = local.features.fslogix ? 1 : 0

  name                  = coalesce(var.profiles.storage_account_name, "st${var.prefix}${var.environment}${random_string.unique.result}")
  resource_group_id     = azurerm_resource_group.platform.id
  location              = var.location
  tags                  = local.tags
  share_name            = local.names.profile_share
  share_quota_gb        = var.profiles.share_quota_gb
  soft_delete_days      = var.profiles.soft_delete_days
  zone_redundant        = local.features.zone_redundant
  private_networking    = local.features.private_networking
  virtual_network_id    = module.network.virtual_network_id
  hosts_subnet_id       = module.network.hosts_subnet_id
  endpoint_subnet_id    = module.network.private_endpoint_subnet_id
  users_group_object_id = var.users_group_object_id
}

# --- Azure Virtual Desktop ---------------------------------------------------------------------

module "host_pool" {
  source = "../modules/host-pool"

  name                = local.names.host_pool
  resource_group_name = azurerm_resource_group.core.name
  location            = var.location
  tags                = local.tags
  max_sessions        = var.hosts.max_sessions
  single_sign_on      = local.features.single_sign_on
  log_analytics       = local.features.monitoring ? { workspace_id = module.monitoring[0].workspace_id } : null
}

module "application_group" {
  source = "../modules/application-group"

  name                  = local.names.app_group
  resource_group_name   = azurerm_resource_group.core.name
  location              = var.location
  tags                  = local.tags
  host_pool_id          = module.host_pool.id
  users_group_object_id = var.users_group_object_id
}

module "workspace" {
  source = "../modules/workspace"

  name                  = local.names.workspace
  friendly_name         = "${upper(var.prefix)} ${var.environment}"
  resource_group_name   = azurerm_resource_group.core.name
  location              = var.location
  tags                  = local.tags
  application_group_ids = { desktop = module.application_group.id }
}

module "scaling_plan" {
  source = "../modules/scaling-plan"
  count  = local.features.scaling_plan ? 1 : 0

  name                = local.names.scaling_plan
  resource_group_name = azurerm_resource_group.core.name
  location            = var.location
  tags                = local.tags
  host_pool_id        = module.host_pool.id
  exclusion_tag       = local.names.exclusion_tag
  schedule            = var.scaling
}

# --- Shared by the hosts -----------------------------------------------------------------------

# Holds the break-glass copy of the hosts' local administrator password.
module "key_vault" {
  source = "../modules/key-vault"

  name              = "kv-${local.suffix}-${substr(random_string.unique.result, 0, 5)}"
  resource_group_id = azurerm_resource_group.core.id
  location          = var.location
  tenant_id         = var.azure.tenant_id
  tags              = local.tags
  purge_protection  = !var.allow_destroy
}

# Entra-joined hosts need this role before a user can sign in to Windows.
resource "azurerm_role_assignment" "vm_user_login" {
  count = var.users_group_object_id == "" ? 0 : 1

  scope                = azurerm_resource_group.hosts.id
  role_definition_name = "Virtual Machine User Login"
  principal_id         = var.users_group_object_id
  principal_type       = "Group"
}
