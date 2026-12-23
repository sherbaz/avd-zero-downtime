# Two generations of hosts share one host pool. Each patch cycle fills the idle generation
# and later empties the other. The only file that changes is environments/<name>/session-hosts.json.

variable "registration_token" {
  description = "Short-lived AVD registration token, created by the rollout workflow. Only new hosts use it."
  type        = string
  sensitive   = true
  default     = ""
}

locals {
  rollout = jsondecode(file("${var.environments_path}/${var.environment}/session-hosts.json"))

  # The name contains a short hash of the image version, so a new image always means new names.
  # That avoids clashes with the Entra ID and Intune records of the hosts being replaced.
  hosts = merge([
    for generation, g in local.rollout.session_hosts : {
      for i in range(g.count) :
      "${local.s.prefix}${substr(generation, 0, 1)}${substr(sha1(g.image_version), 0, 4)}${format("%02d", i + 1)}" => {
        generation    = generation
        image_version = g.image_version
        zone          = local.s.features.zone_redundant ? tostring(i % 3 + 1) : null
      }
    }
  ]...)

  gallery_subscription = coalesce(local.s.image.gallery_subscription, data.azurerm_client_config.current.subscription_id)
  image_definition_id = join("/", [
    "/subscriptions/${local.gallery_subscription}/resourceGroups/${local.s.image.gallery_resource_group}",
    "providers/Microsoft.Compute/galleries/${local.s.image.gallery_name}/images/${local.s.image.definition}",
  ])
}

data "azurerm_client_config" "current" {}

# A misspelled generation or an empty active generation must fail here, not in Azure.
resource "terraform_data" "rollout_is_valid" {
  input = local.rollout.active_generation

  lifecycle {
    precondition {
      condition     = toset(keys(local.rollout.session_hosts)) == toset(["blue", "green"])
      error_message = "session_hosts must contain exactly \"blue\" and \"green\"."
    }

    precondition {
      condition     = try(local.rollout.session_hosts[local.rollout.active_generation].count, 0) > 0
      error_message = "active_generation must name a generation with at least one host."
    }

    precondition {
      condition     = alltrue([for g in values(local.rollout.session_hosts) : g.count == 0 || !contains(["", "CHANGE-ME"], g.image_version)])
      error_message = "A generation with hosts needs an image_version. Run the Propose rollout workflow to set it."
    }

    precondition {
      condition     = alltrue([for g in values(local.rollout.session_hosts) : g.count >= 0 && g.count <= 99])
      error_message = "count must be between 0 and 99."
    }
  }
}

resource "random_password" "local_admin" {
  length           = 24
  min_lower        = 2
  min_upper        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#%*-_=+"
}

resource "random_string" "key_vault" {
  length  = 5
  upper   = false
  special = false
}

# Break-glass copy of the local administrator password.
resource "azurerm_key_vault" "hosts" {
  name                          = "kv-${local.s.prefix}-${local.s.environment}-${random_string.key_vault.result}"
  resource_group_name           = local.s.names.core_rg
  location                      = local.s.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  purge_protection_enabled      = local.s.environment == "prod"
  public_network_access_enabled = true
  tags                          = local.s.tags
}

# Written through Azure Resource Manager, so the workflow needs no data-plane access to the vault.
# An action, not a resource: Azure Resource Manager can write secrets but cannot delete them.
resource "azapi_resource_action" "local_admin_password" {
  type        = "Microsoft.KeyVault/vaults/secrets@2023-07-01"
  resource_id = "${azurerm_key_vault.hosts.id}/secrets/local-admin-password"
  method      = "PUT"

  sensitive_body = {
    properties = {
      value = random_password.local_admin.result
    }
  }
}

module "host" {
  source   = "../modules/session-host"
  for_each = local.hosts

  name                 = each.key
  generation           = each.value.generation
  image_version        = each.value.image_version
  zone                 = each.value.zone
  settings             = local.s
  image_definition_id  = local.image_definition_id
  resource_group_name  = local.s.names.hosts_rg
  subnet_id            = local.platform.hosts_subnet_id
  profile_share_path   = local.platform.profile_share_path
  data_collection_rule = local.platform.data_collection_rule_id
  admin_password       = random_password.local_admin.result
  registration_token   = var.registration_token

  depends_on = [terraform_data.rollout_is_valid]
}

output "hosts" {
  value = { for name, h in local.hosts : name => h.generation }
}
