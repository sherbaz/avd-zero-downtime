# Log Analytics workspace and the rule that says what hosts send to it, from Azure Verified Modules.

module "workspace" {
  source  = "Azure/avm-res-operationalinsights-workspace/azurerm"
  version = "0.8.0"

  name             = var.workspace_name
  parent_id        = var.resource_group_id
  location         = var.location
  tags             = var.tags
  enable_telemetry = false

  log_analytics_workspace_sku               = "PerGB2018"
  log_analytics_workspace_retention_in_days = 30

  # Nothing uses the workspace keys, so keep them out of the state file.
  log_analytics_workspace_shared_keys_retrieval_enabled = false

  # The hosts' agents and the pipeline use the public endpoint and sign in with Entra ID.
  log_analytics_workspace_internet_ingestion_enabled = "true"
  log_analytics_workspace_internet_query_enabled     = "true"
}

module "host_rule" {
  source  = "Azure/avm-res-insights-datacollectionrule/azurerm"
  version = "0.2.0"

  name             = var.rule_name
  parent_id        = var.resource_group_id
  location         = var.location
  kind             = "Windows"
  tags             = var.tags
  enable_telemetry = false

  destinations = {
    log_analytics = [{ name = "logs", workspace_resource_id = module.workspace.resource_id }]
  }

  data_flows = [{ streams = ["Microsoft-Perf", "Microsoft-Event"], destinations = ["logs"] }]

  data_sources = {
    performance_counters = [{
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
    }]

    windows_event_logs = [{
      name    = "host-events"
      streams = ["Microsoft-Event"]
      x_path_queries = [
        "System!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Application!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Microsoft-FSLogix-Apps/Operational!*[System[(Level=1 or Level=2 or Level=3)]]",
        "Microsoft-Windows-TerminalServices-LocalSessionManager/Operational!*[System[(Level=1 or Level=2 or Level=3)]]",
      ]
    }]
  }
}
