# The host pool, from the Azure Verified Module.

module "host_pool" {
  source  = "Azure/avm-res-desktopvirtualization-hostpool/azurerm"
  version = "0.6.0"

  location            = var.location
  resource_group_name = var.resource_group_name
  enable_telemetry    = false

  virtual_desktop_host_pool_name                     = var.name
  virtual_desktop_host_pool_resource_group_name      = var.resource_group_name
  virtual_desktop_host_pool_type                     = "Pooled"
  virtual_desktop_host_pool_load_balancer_type       = "BreadthFirst"
  virtual_desktop_host_pool_maximum_sessions_allowed = var.max_sessions
  virtual_desktop_host_pool_start_vm_on_connect      = true
  virtual_desktop_host_pool_tags                     = var.tags

  # The clipboard works. The user's own drives, printers and other devices stay on their computer.
  virtual_desktop_host_pool_custom_rdp_properties = {
    drivestoredirect     = ""
    devicestoredirect    = ""
    usbdevicestoredirect = ""
    redirectcomports     = 0
    redirectprinters     = 0
    custom_properties = merge(
      { targetisaadjoined = "i:1" },
      var.single_sign_on ? { enablerdsaadauth = "i:1" } : {},
    )
  }

  # Keeps updates of the AVD agent itself out of working hours. The time zone is set here, because azurerm 4.81
  # leaves out the schedule of a new host pool when use_session_host_timezone is on, and Azure then refuses it.
  virtual_desktop_host_pool_scheduled_agent_updates = {
    enabled  = true
    timezone = var.time_zone
    schedule = [{ day_of_week = "Sunday", hour_of_day = 2 }]
  }

  diagnostic_settings = var.log_analytics == null ? {} : {
    logs = {
      name                  = "to-log-analytics"
      workspace_resource_id = var.log_analytics.workspace_id
      metric_categories     = []
    }
  }
}
