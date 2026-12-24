# Feature defaults and resource names. session-hosts/locals.tf is an identical copy. A test checks this.

locals {
  features = merge({
    intune             = true  # Enrol hosts in Intune and check policies before opening them
    fslogix            = true  # Roaming profiles on Azure Files
    private_networking = true  # Private endpoint for the profile share
    nat_gateway        = true  # Explicit outbound internet for hosts
    zone_redundant     = true  # Spread hosts over zones, zone-redundant profile storage
    scaling_plan       = true  # Autoscale
    monitoring         = true  # Log Analytics, Azure Monitor Agent, diagnostics
    single_sign_on     = true  # Entra ID single sign-on to the desktop
    shared_storage     = false # File shares for data that must outlast the hosts
    entra_join         = true  # Join hosts to Entra ID. Without it, users cannot connect
  }, var.features)

  suffix = "${var.prefix}-${var.environment}"

  names = {
    platform_rg   = var.existing.platform_resource_group.use ? var.existing.platform_resource_group.name : "rg-${local.suffix}-platform"
    core_rg       = var.existing.avd_resource_group.use ? var.existing.avd_resource_group.name : "rg-${local.suffix}-core"
    hosts_rg      = var.existing.hosts_resource_group.use ? var.existing.hosts_resource_group.name : "rg-${local.suffix}-hosts"
    host_pool     = "hp-${local.suffix}"
    app_group     = "ag-${local.suffix}-desktop"
    workspace     = "ws-${local.suffix}"
    scaling_plan  = "sp-${local.suffix}"
    vnet          = "vnet-${local.suffix}"
    log_analytics = "log-${local.suffix}"
    exclusion_tag = "avd-autoscale-exclude"

    # Computer names must differ between environments too, because Entra ID refuses duplicates.
    host_prefix = "${var.prefix}${substr(var.environment, 0, 1)}"
  }

  # Read by the scripts.
  log_analytics_id = var.existing.log_analytics_workspace.use ? var.existing.log_analytics_workspace.id : join("/", [
    "/subscriptions/${var.azure.subscription_id}/resourceGroups/${local.names.platform_rg}",
    "providers/Microsoft.OperationalInsights/workspaces/${local.names.log_analytics}",
  ])

  # Groups per role. Empty means that the code does not assign the role.
  users = var.users_group_object_id == "" ? [] : [var.users_group_object_id]
  role_groups = {
    for name, role in {
      for name, role in var.role_assignments : name => role if name != "pipeline_identities"
      } : name => !role.create ? [] : length(role.group_ids) > 0 ? role.group_ids : (
      contains(["desktop_users", "vm_user_login", "profile_users", "shared_storage_users"], name) ? local.users : []
    )
  }

  # Single users get the roles for users only.
  role_users = {
    for name, role in var.role_assignments : name => role.create && contains(["desktop_users", "vm_user_login", "profile_users", "shared_storage_users"], name) ? var.users_object_ids : []
    if name != "pipeline_identities"
  }

  tags = merge({
    workload    = "avd"
    environment = var.environment
    managed-by  = "terraform"
  }, var.tags)
}
