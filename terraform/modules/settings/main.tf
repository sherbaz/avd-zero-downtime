# Reads environments/<name>/environment.json, fills in defaults and checks the result.
# Every stack uses this module, so a feature switch means the same thing everywhere.

variable "environment" {
  description = "Folder name under environments/."
  type        = string
}

variable "environments_path" {
  description = "Folder that holds the environments. Only the tests change it."
  type        = string
}

locals {
  raw = jsondecode(file("${var.environments_path}/${var.environment}/environment.json"))

  feature_defaults = {
    intune             = true # Enrol hosts in Intune and check policies before opening them
    fslogix            = true # Roaming profiles on Azure Files
    private_networking = true # Private endpoint for the profile share
    nat_gateway        = true # Explicit outbound internet for hosts
    zone_redundant     = true # Spread hosts over zones, zone-redundant profile storage
    scaling_plan       = true # Autoscale
    monitoring         = true # Log Analytics, Azure Monitor Agent, diagnostics
    single_sign_on     = true # Entra ID single sign-on to the desktop
  }

  features = merge(local.feature_defaults, try(local.raw.features, {}))

  network_defaults = {
    address_space           = "10.60.0.0/22"
    hosts_subnet            = "10.60.0.0/23"
    private_endpoint_subnet = "10.60.2.0/27"
    dns_servers             = []
    hub_vnet_id             = ""
  }

  hosts_defaults = {
    vm_size              = "Standard_D4as_v5"
    max_sessions         = 10
    os_disk_type         = "Premium_LRS"
    os_disk_size_gb      = 128
    trusted_launch       = true
    encryption_at_host   = false
    admin_username       = "avdlocaladmin"
    time_zone            = "UTC"
    disconnected_timeout = 8 # hours before a disconnected session is signed out
  }

  image_defaults = {
    source                   = "gallery" # "gallery" or "marketplace"
    gallery_name             = "galavd"
    gallery_resource_group   = "rg-avd-images"
    gallery_subscription     = ""
    definition               = "win11-avd"
    publisher                = "MicrosoftWindowsDesktop"
    offer                    = "windows-11"
    sku                      = "win11-25h2-avd"
    reader_principal_ids     = []
    build_vm_size            = "Standard_D4as_v5"
    replication_storage_type = "Standard_ZRS"
  }

  fslogix_defaults = {
    share_quota_gb       = 1024
    profile_size_mb      = 30000
    soft_delete_days     = 14
    storage_account_name = ""
  }

  scaling_defaults = {
    time_zone              = "UTC"
    ramp_up_start          = "07:00"
    peak_start             = "09:00"
    ramp_down_start        = "17:00"
    off_peak_start         = "19:00"
    minimum_hosts_percent  = 25
    capacity_threshold     = 60
    ramp_down_threshold    = 90
    ramp_down_wait_minutes = 30
  }

  network = merge(local.network_defaults, try(local.raw.network, {}))
  hosts   = merge(local.hosts_defaults, try(local.raw.hosts, {}))
  image   = merge(local.image_defaults, try(local.raw.image, {}))
  fslogix = merge(local.fslogix_defaults, try(local.raw.fslogix, {}))
  scaling = merge(local.scaling_defaults, try(local.raw.scaling, {}))

  unknown_features = setsubtract(keys(try(local.raw.features, {})), keys(local.feature_defaults))

  names = {
    platform_rg     = "rg-${local.raw.prefix}-${var.environment}-platform"
    core_rg         = "rg-${local.raw.prefix}-${var.environment}-core"
    hosts_rg        = "rg-${local.raw.prefix}-${var.environment}-hosts"
    host_pool       = "hp-${local.raw.prefix}-${var.environment}"
    app_group       = "ag-${local.raw.prefix}-${var.environment}-desktop"
    workspace       = "ws-${local.raw.prefix}-${var.environment}"
    scaling_plan    = "sp-${local.raw.prefix}-${var.environment}"
    vnet            = "vnet-${local.raw.prefix}-${var.environment}"
    log_analytics   = "log-${local.raw.prefix}-${var.environment}"
    profile_share   = "profiles"
    exclusion_tag   = "avd-autoscale-exclude"
    host_generation = "avd-generation"
  }
}

output "settings" {
  description = "Complete settings for the environment."
  value = {
    environment           = var.environment
    prefix                = local.raw.prefix
    location              = local.raw.location
    users_group_object_id = try(local.raw.users_group_object_id, "")
    state                 = local.raw.state
    features              = local.features
    network               = local.network
    hosts                 = local.hosts
    image                 = local.image
    fslogix               = local.fslogix
    scaling               = local.scaling
    names                 = local.names
    tags = merge({
      workload    = "avd"
      environment = var.environment
      managed-by  = "terraform"
    }, try(local.raw.tags, {}))
  }

  precondition {
    condition     = length(local.unknown_features) == 0
    error_message = "Unknown feature switches in environment.json: ${join(", ", local.unknown_features)}."
  }

  precondition {
    condition     = can(regex("^[a-z][a-z0-9]{1,5}$", local.raw.prefix))
    error_message = "prefix must be 2 to 6 lowercase letters or digits, starting with a letter."
  }

  precondition {
    condition     = contains(["gallery", "marketplace"], local.image.source)
    error_message = "image.source must be \"gallery\" or \"marketplace\"."
  }

  precondition {
    condition     = local.hosts.disconnected_timeout >= 1
    error_message = "hosts.disconnected_timeout must be at least 1 hour."
  }
}
