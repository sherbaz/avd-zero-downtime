# Two generations of hosts share one host pool. Each patch cycle fills the idle generation
# and later empties the other. The only file that changes is config/<environment>.hosts.tfvars.json.

variable "registration_token" {
  description = "Short-lived AVD registration token, created by the pipeline. Only new hosts use it."
  type        = string
  sensitive   = true
  default     = ""
}

data "terraform_remote_state" "infrastructure" {
  backend = "azurerm"

  config = {
    subscription_id      = var.azure.subscription_id
    resource_group_name  = var.state.resource_group
    storage_account_name = var.state.storage_account
    container_name       = var.state.container
    key                  = "infrastructure.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  infrastructure = data.terraform_remote_state.infrastructure.outputs

  # The name contains a short hash of the image version, so a new image always means new names.
  # That avoids clashes with the Entra ID and Intune records of the hosts being replaced.
  hosts = merge([
    for generation, g in var.session_hosts : {
      for i in range(g.count) :
      "${local.names.host_prefix}${substr(generation, 0, 1)}${substr(sha1(g.image_version), 0, 4)}${format("%02d", i + 1)}" => {
        generation    = generation
        image_version = g.image_version
        zone          = local.features.zone_redundant ? tostring(i % 3 + 1) : null
      }
    }
  ]...)

  gallery_image_id = join("/", [
    "/subscriptions/${coalesce(var.gallery.subscription_id, var.azure.subscription_id)}/resourceGroups/${var.gallery.resource_group}",
    "providers/Microsoft.Compute/galleries/${var.gallery.name}/images/${var.gallery.definition}",
  ])
}

# An empty active generation must fail here, not in Azure.
resource "terraform_data" "rollout_is_valid" {
  input = var.active_generation

  lifecycle {
    precondition {
      condition     = try(var.session_hosts[var.active_generation].count, 0) > 0
      error_message = "active_generation must name a generation with at least one host."
    }

    precondition {
      condition     = alltrue([for g in values(var.session_hosts) : g.count == 0 || g.image_version != ""])
      error_message = "A generation with hosts needs an image_version. Run the Propose rollout workflow to set it."
    }
  }
}

module "host" {
  source   = "../modules/session-host"
  for_each = local.hosts

  name                = each.key
  generation          = each.value.generation
  zone                = each.value.zone
  resource_group_name = local.names.hosts_rg
  location            = var.location
  tags                = local.tags
  exclusion_tag       = local.names.exclusion_tag
  host_pool           = local.names.host_pool
  subnet_id           = local.infrastructure.hosts_subnet_id
  size                = var.hosts

  image = {
    version           = each.value.image_version
    gallery_image_id  = var.image.source == "gallery" ? local.gallery_image_id : null
    marketplace_image = var.image.source == "gallery" ? null : { publisher = var.image.publisher, offer = var.image.offer, sku = var.image.sku }
  }

  entra_join              = local.features.entra_join
  intune                  = local.features.intune
  monitoring              = local.features.monitoring
  data_collection_rule_id = local.infrastructure.data_collection_rule_id
  profile_share_path      = local.infrastructure.profile_share_path
  profile_size_mb         = var.profiles.profile_size_mb
  shared_drives           = local.infrastructure.shared_drives
  key_vault_id            = local.infrastructure.key_vault_id
  registration_token      = var.registration_token

  # In a group with other machines, these roles must reach only the session hosts.
  logins = var.existing.hosts_resource_group.use ? {
    "Virtual Machine User Login"          = { group_ids = local.role_groups.vm_user_login, user_ids = local.role_users.vm_user_login }
    "Virtual Machine Administrator Login" = { group_ids = local.role_groups.vm_admin_login, user_ids = local.role_users.vm_admin_login }
  } : {}

  depends_on = [terraform_data.rollout_is_valid]
}

output "hosts" {
  value = { for name, h in local.hosts : name => h.generation }
}
