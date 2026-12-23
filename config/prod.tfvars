# Production: gets a change after nonprod, and only after an approval.

environment = "prod"

# Off until the setup script has prepared Azure. The pipeline skips an environment that is off.
enabled = false

# Filled in by bootstrap/Initialize-Environment.ps1. None of it is secret.
azure = {
  tenant_id        = "CHANGE-ME"
  subscription_id  = "CHANGE-ME"
  deploy_client_id = "CHANGE-ME"
  plan_client_id   = "CHANGE-ME"
}

state = {
  resource_group  = "rg-avd-tfstate"
  storage_account = "CHANGE-ME"
  container       = "tfstate-prod"
}

# Object ID of the Entra group whose members get a desktop. Empty means nobody is assigned.
users_group_object_id = ""

allow_destroy = false

# Who approves a production change: up to six GitHub users ("name") or teams ("organisation/team").
# The setup script makes them required reviewers in GitHub, so run it again after a change here.
approvers = []

features = {
  intune             = true
  fslogix            = true
  private_networking = true
  nat_gateway        = true
  zone_redundant     = true
  scaling_plan       = true
  monitoring         = true
  single_sign_on     = true
}

network = {
  address_space           = "10.60.12.0/22"
  hosts_subnet            = "10.60.12.0/23"
  private_endpoint_subnet = "10.60.14.0/27"
  dns_servers             = []
  hub_vnet_id             = ""
}

# Images built by the Image build workflow, from the gallery in config/common.tfvars.
image = {
  source = "gallery"
}

hosts = {
  vm_size              = "Standard_D4as_v5"
  max_sessions         = 10
  os_disk_type         = "Premium_LRS"
  os_disk_size_gb      = 128
  time_zone            = "AUS Eastern Standard Time"
  disconnected_timeout = 8
}

profiles = {
  share_quota_gb   = 1024
  profile_size_mb  = 30000
  soft_delete_days = 14
}

scaling = {
  time_zone             = "AUS Eastern Standard Time"
  ramp_up_start         = "07:00"
  peak_start            = "09:00"
  ramp_down_start       = "17:00"
  off_peak_start        = "19:00"
  minimum_hosts_percent = 25
}

rollout = {
  validation_timeout_minutes = 120
  canary_watch_minutes       = 30
  rollback_window_hours      = 48
  warn_every_hours           = 12
  active_session_limit_hours = 72
}

validation = {
  # Names of Intune policies that a host must have before users are let in.
  required_policies = []

  # Applications that a host must have. Add test_command to run a check as well.
  applications = [
    { name = "Microsoft Edge", path = "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe" },
  ]
}
