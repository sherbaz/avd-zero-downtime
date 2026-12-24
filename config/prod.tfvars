# Production: gets a change after nonprod, and only after an approval.

environment = "prod"

# Off until the setup script has prepared Azure. The pipeline skips an environment that is off.
enabled = false

# Filled in by bootstrap/Initialize-Environment.ps1. None of it is secret. With -HideIds it stays CHANGE-ME here.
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

  # Set these to true when you made them yourself. The setup script then leaves their settings alone.
  use_existing_resource_group  = false
  use_existing_storage_account = false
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
  shared_storage     = false
  entra_join         = true
}

network = {
  address_space           = "10.60.12.0/22"
  hosts_subnet            = "10.60.12.0/23"
  private_endpoint_subnet = "10.60.14.0/27"
  dns_servers             = []
  hub_vnet_id             = ""
}

# Use what is already there. With use = true the code uses it, and never changes or deletes it. With use = false it
# creates its own. Decide before the first deployment. docs/existing.md says what each one needs.
existing = {
  # By name, in this environment's subscription.
  platform_resource_group = { use = false, name = "" }
  avd_resource_group      = { use = false, name = "" }
  hosts_resource_group    = { use = false, name = "" }

  # Subnets by name, in the existing virtual network. Everything else by resource ID.
  virtual_network         = { use = false, id = "" }
  hosts_subnet            = { use = false, name = "" }
  private_endpoint_subnet = { use = false, name = "" }
  network_security_group  = { use = false, id = "" }
  nat_gateway             = { use = false, id = "" }
  route_table             = { use = false, id = "" }
  private_dns_zone        = { use = false, id = "" }

  log_analytics_workspace = { use = false, id = "" }
  key_vault               = { use = false, id = "" }
  profile_storage         = { use = false, id = "" }
  shared_storage          = { use = false, id = "" }
  avd_workspace           = { use = false, id = "" }
}

# Set create to false for a role that you assign yourself. group_ids are object IDs of Entra groups.
role_assignments = {
  # What the pipeline and AVD itself need. Assigned by the setup script.
  pipeline_identities = { create = true }

  # For users. Empty group_ids means the group in users_group_object_id.
  desktop_users        = { create = true, group_ids = [] }
  vm_user_login        = { create = true, group_ids = [] }
  profile_users        = { create = true, group_ids = [] }
  shared_storage_users = { create = true, group_ids = [] }

  # For administrators. Empty group_ids means nobody.
  vm_admin_login        = { create = true, group_ids = [] }
  profile_admins        = { create = true, group_ids = [] }
  shared_storage_admins = { create = true, group_ids = [] }
  session_operators     = { create = true, group_ids = [] }
  password_readers      = { create = true, group_ids = [] }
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

  # Extra drives on every host, such as { drive_letter = "F", size_gb = 128, label = "Apps" }.
  # They are deleted with the host, so at the latest with the next patch. Use shared_storage for data that must stay.
  data_disks = []
}

# File shares for data that must outlast the hosts, when the shared_storage feature is on. Every user gets them as
# drives. The key is the name of the share.
shared_storage = {
  soft_delete_days = 14
  shares = {
    shared = { drive_letter = "S", quota_gb = 1024 }
  }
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

  # Your own scripts from the validation folder. See docs/validation.md.
  # { name = "File server", file = "Test-FileServer.ps1", run_on = "host", settings = { SERVER = "files.contoso.com" } },
  scripts = []
}
