# Autoscale, from the Azure Verified Module.

module "scaling_plan" {
  source  = "Azure/avm-res-desktopvirtualization-scalingplan/azurerm"
  version = "0.4.0"

  location         = var.location
  enable_telemetry = false

  virtual_desktop_scaling_plan_name                = var.name
  virtual_desktop_scaling_plan_resource_group_name = var.resource_group_name
  virtual_desktop_scaling_plan_time_zone           = var.schedule.time_zone
  virtual_desktop_scaling_plan_exclusion_tag       = var.exclusion_tag
  virtual_desktop_scaling_plan_tags                = var.tags

  virtual_desktop_scaling_plan_host_pool = [{ hostpool_id = var.host_pool_id, scaling_plan_enabled = true }]

  virtual_desktop_scaling_plan_schedule = [{
    name         = "every-day"
    days_of_week = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    ramp_up_start_time                 = var.schedule.ramp_up_start
    ramp_up_load_balancing_algorithm   = "BreadthFirst"
    ramp_up_minimum_hosts_percent      = var.schedule.minimum_hosts_percent
    ramp_up_capacity_threshold_percent = var.schedule.capacity_threshold

    peak_start_time               = var.schedule.peak_start
    peak_load_balancing_algorithm = "BreadthFirst"

    ramp_down_start_time                 = var.schedule.ramp_down_start
    ramp_down_load_balancing_algorithm   = "DepthFirst"
    ramp_down_minimum_hosts_percent      = var.schedule.minimum_hosts_percent
    ramp_down_capacity_threshold_percent = var.schedule.ramp_down_threshold
    ramp_down_stop_hosts_when            = "ZeroSessions"
    ramp_down_wait_time_minutes          = var.schedule.ramp_down_wait_minutes
    ramp_down_notification_message       = "This desktop is scaling down. Your session is not affected."

    # Never sign users out to save money. This is part of the no-abrupt-logoff rule.
    ramp_down_force_logoff_users = false

    off_peak_start_time               = var.schedule.off_peak_start
    off_peak_load_balancing_algorithm = "DepthFirst"
  }]
}
