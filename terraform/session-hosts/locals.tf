# Feature defaults and resource names. session-hosts/locals.tf is an identical copy. A test checks this.

locals {
  features = merge({
    intune             = true # Enrol hosts in Intune and check policies before opening them
    fslogix            = true # Roaming profiles on Azure Files
    private_networking = true # Private endpoint for the profile share
    nat_gateway        = true # Explicit outbound internet for hosts
    zone_redundant     = true # Spread hosts over zones, zone-redundant profile storage
    scaling_plan       = true # Autoscale
    monitoring         = true # Log Analytics, Azure Monitor Agent, diagnostics
    single_sign_on     = true # Entra ID single sign-on to the desktop
  }, var.features)

  suffix = "${var.prefix}-${var.environment}"

  names = {
    platform_rg   = "rg-${local.suffix}-platform"
    core_rg       = "rg-${local.suffix}-core"
    hosts_rg      = "rg-${local.suffix}-hosts"
    host_pool     = "hp-${local.suffix}"
    app_group     = "ag-${local.suffix}-desktop"
    workspace     = "ws-${local.suffix}"
    scaling_plan  = "sp-${local.suffix}"
    vnet          = "vnet-${local.suffix}"
    log_analytics = "log-${local.suffix}"
    profile_share = "profiles"
    exclusion_tag = "avd-autoscale-exclude"

    # Computer names must differ between environments too, because Entra ID refuses duplicates.
    host_prefix = "${var.prefix}${substr(var.environment, 0, 1)}"
  }

  tags = merge({
    workload    = "avd"
    environment = var.environment
    managed-by  = "terraform"
  }, var.tags)
}
