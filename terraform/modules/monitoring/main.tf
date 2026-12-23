# Log Analytics workspace, new or existing, and the rule that says what hosts send to it. From Azure Verified Modules.

data "azapi_resource" "existing" {
  count = var.use_existing ? 1 : 0

  type                   = "Microsoft.OperationalInsights/workspaces@2023-09-01"
  resource_id            = var.existing_workspace_id
  response_export_values = []
}

locals {
  workspace_id = var.use_existing ? var.existing_workspace_id : module.workspace[0].resource_id

  # Azure wants the rule in the region of the workspace.
  rule_location = var.use_existing ? data.azapi_resource.existing[0].location : var.location
}

module "workspace" {
  source  = "Azure/avm-res-operationalinsights-workspace/azurerm"
  version = "0.8.0"
  count   = var.use_existing ? 0 : 1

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
  location         = local.rule_location
  kind             = "Windows"
  tags             = var.tags
  enable_telemetry = false

  destinations = {
    log_analytics = [{ name = "logs", workspace_resource_id = local.workspace_id }]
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
