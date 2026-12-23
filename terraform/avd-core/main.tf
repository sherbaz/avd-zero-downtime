resource "azurerm_resource_group" "core" {
  name     = local.s.names.core_rg
  location = local.s.location
  tags     = local.s.tags
}

# Session hosts get their own group, so the user sign-in role below covers new hosts automatically.
resource "azurerm_resource_group" "hosts" {
  name     = local.s.names.hosts_rg
  location = local.s.location
  tags     = local.s.tags
}

resource "azurerm_virtual_desktop_host_pool" "avd" {
  name                     = local.s.names.host_pool
  resource_group_name      = azurerm_resource_group.core.name
  location                 = azurerm_resource_group.core.location
  type                     = "Pooled"
  load_balancer_type       = "BreadthFirst"
  maximum_sessions_allowed = local.s.hosts.max_sessions
  start_vm_on_connect      = true
  tags                     = local.s.tags

  custom_rdp_properties = join("", [
    "targetisaadjoined:i:1;",
    local.s.features.single_sign_on ? "enablerdsaadauth:i:1;" : "",
    "drivestoredirect:s:;usbdevicestoredirect:s:;redirectclipboard:i:1;audiomode:i:0;",
  ])

  # Keeps updates of the AVD agent itself out of working hours.
  scheduled_agent_updates {
    enabled                   = true
    use_session_host_timezone = true

    schedule {
      day_of_week = "Sunday"
      hour_of_day = 2
    }
  }
}

resource "azurerm_virtual_desktop_application_group" "desktop" {
  name                         = local.s.names.app_group
  resource_group_name          = azurerm_resource_group.core.name
  location                     = azurerm_resource_group.core.location
  type                         = "Desktop"
  host_pool_id                 = azurerm_virtual_desktop_host_pool.avd.id
  friendly_name                = "Desktop"
  default_desktop_display_name = "Desktop"
  tags                         = local.s.tags
}

resource "azurerm_virtual_desktop_workspace" "avd" {
  name                = local.s.names.workspace
  resource_group_name = azurerm_resource_group.core.name
  location            = azurerm_resource_group.core.location
  friendly_name       = "${upper(local.s.prefix)} ${local.s.environment}"
  tags                = local.s.tags
}

resource "azurerm_virtual_desktop_workspace_application_group_association" "desktop" {
  workspace_id         = azurerm_virtual_desktop_workspace.avd.id
  application_group_id = azurerm_virtual_desktop_application_group.desktop.id
}

resource "azurerm_virtual_desktop_scaling_plan" "avd" {
  count = local.s.features.scaling_plan ? 1 : 0

  name                = local.s.names.scaling_plan
  resource_group_name = azurerm_resource_group.core.name
  location            = azurerm_resource_group.core.location
  time_zone           = local.s.scaling.time_zone
  exclusion_tag       = local.s.names.exclusion_tag
  tags                = local.s.tags

  schedule {
    name         = "every-day"
    days_of_week = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    ramp_up_start_time                 = local.s.scaling.ramp_up_start
    ramp_up_load_balancing_algorithm   = "BreadthFirst"
    ramp_up_minimum_hosts_percent      = local.s.scaling.minimum_hosts_percent
    ramp_up_capacity_threshold_percent = local.s.scaling.capacity_threshold

    peak_start_time               = local.s.scaling.peak_start
    peak_load_balancing_algorithm = "BreadthFirst"

    ramp_down_start_time                 = local.s.scaling.ramp_down_start
    ramp_down_load_balancing_algorithm   = "DepthFirst"
    ramp_down_minimum_hosts_percent      = local.s.scaling.minimum_hosts_percent
    ramp_down_capacity_threshold_percent = local.s.scaling.ramp_down_threshold
    ramp_down_stop_hosts_when            = "ZeroSessions"
    ramp_down_wait_time_minutes          = local.s.scaling.ramp_down_wait_minutes
    ramp_down_notification_message       = "This desktop is scaling down. Your session is not affected."

    # Never sign users out to save money. This is part of the no-abrupt-logoff rule.
    ramp_down_force_logoff_users = false

    off_peak_start_time               = local.s.scaling.off_peak_start
    off_peak_load_balancing_algorithm = "DepthFirst"
  }

  host_pool {
    hostpool_id          = azurerm_virtual_desktop_host_pool.avd.id
    scaling_plan_enabled = true
  }
}

resource "azurerm_role_assignment" "desktop_users" {
  count = local.s.users_group_object_id == "" ? 0 : 1

  scope                = azurerm_virtual_desktop_application_group.desktop.id
  role_definition_name = "Desktop Virtualization User"
  principal_id         = local.s.users_group_object_id
  principal_type       = "Group"
}

# Entra-joined hosts also need this role before a user can sign in to Windows.
resource "azurerm_role_assignment" "vm_user_login" {
  count = local.s.users_group_object_id == "" ? 0 : 1

  scope                = azurerm_resource_group.hosts.id
  role_definition_name = "Virtual Machine User Login"
  principal_id         = local.s.users_group_object_id
  principal_type       = "Group"
}

resource "azurerm_monitor_diagnostic_setting" "host_pool" {
  count = local.s.features.monitoring ? 1 : 0

  name                       = "to-log-analytics"
  target_resource_id         = azurerm_virtual_desktop_host_pool.avd.id
  log_analytics_workspace_id = local.platform.log_analytics_id

  enabled_log {
    category_group = "allLogs"
  }
}

output "host_pool_id" {
  value = azurerm_virtual_desktop_host_pool.avd.id
}

output "hosts_resource_group" {
  value = azurerm_resource_group.hosts.name
}
