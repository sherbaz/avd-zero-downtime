resource "azurerm_log_analytics_workspace" "avd" {
  count = local.s.features.monitoring ? 1 : 0

  name                = local.s.names.log_analytics
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.s.tags
}

resource "azurerm_monitor_data_collection_rule" "hosts" {
  count = local.s.features.monitoring ? 1 : 0

  name                = "microsoft-avdi-${local.s.prefix}-${local.s.environment}"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  kind                = "Windows"
  tags                = local.s.tags

  destinations {
    log_analytics {
      name                  = "logs"
      workspace_resource_id = azurerm_log_analytics_workspace.avd[0].id
    }
  }

  data_flow {
    streams      = ["Microsoft-Perf", "Microsoft-Event"]
    destinations = ["logs"]
  }

  data_sources {
    performance_counter {
      name                          = "host-performance"
      streams                       = ["Microsoft-Perf"]
      sampling_frequency_in_seconds = 60
      counter_specifiers = [
        "\\Processor Information(_Total)\\% Processor Time",
        "\\Memory\\Available Mbytes",
        "\\LogicalDisk(C:)\\% Free Space",
        "\\LogicalDisk(C:)\\Avg. Disk Queue Length",
        "\\Terminal Services(*)\\Active Sessions",
        "\\Terminal Services(*)\\Inactive Sessions",
        "\\User Input Delay per Session(*)\\Max Input Delay",
      ]
    }

    windows_event_log {
      name    = "host-events"
      streams = ["Microsoft-Event"]
      x_path_queries = [
        "System!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Application!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Microsoft-FSLogix-Apps/Operational!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Microsoft-Windows-TerminalServices-LocalSessionManager/Operational!*[System[(Level=1 or Level=2 or Level=3)]]",
      ]
    }
  }
}
