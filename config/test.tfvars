# Test: the first environment to get every change. Small, cheap, and with every extra switched off.

environment = "test"

# Off until the setup script has prepared Azure. The pipeline skips an environment that is off.
enabled = true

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
  container       = "tfstate-test"

  # Set these to true when you made them yourself. The setup script then leaves their settings alone.
  use_existing_resource_group  = false
  use_existing_storage_account = false
}

# Object ID of the Entra group whose members get a desktop. Empty means nobody is assigned.
users_group_object_id = ""

# Object IDs of single users who get a desktop too. For a directory where you cannot create a group.
users_object_ids = []

# Lets the Destroy workflow delete this environment.
allow_destroy = true

# Turn these on one at a time. docs/settings.md lists what each one needs.
features = {
  intune             = false
  fslogix            = false
  private_networking = false
  nat_gateway        = false
  zone_redundant     = false
  scaling_plan       = false
  monitoring         = false
  single_sign_on     = false
  shared_storage     = false

  # Hosts stay outside the directory, and nobody can sign in to a desktop. To change this once there are hosts,
  # destroy the environment and deploy it again.
  entra_join = false
}

network = {
  address_space           = "10.60.0.0/22"
  hosts_subnet            = "10.60.0.0/23"
  private_endpoint_subnet = "10.60.2.0/27"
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

# A Microsoft image, so no image has to be built first. Change source to "gallery" to test your own images here.
image = {
  source    = "marketplace"
  publisher = "MicrosoftWindowsDesktop"
  offer     = "windows-11"
  sku       = "win11-25h2-avd"
}

hosts = {
  vm_size              = "Standard_B2as_v2"
  max_sessions         = 4
  os_disk_type         = "StandardSSD_LRS"
  time_zone            = "AUS Eastern Standard Time"
  disconnected_timeout = 1

  # Extra drives on every host, such as { drive_letter = "F", size_gb = 128, label = "Apps" }.
  # They are deleted with the host, so at the latest with the next patch. Use shared_storage for data that must stay.
  data_disks = []
}

# File shares for data that must outlast the hosts, when the shared_storage feature is on. Every user gets them as
# drives. The key is the name of the share.
shared_storage = {
  soft_delete_days = 14
  shares = {
    shared = { drive_letter = "S", quota_gb = 100 }
  }
}

rollout = {
  validation_timeout_minutes = 35
  canary_watch_minutes       = 2
  rollback_window_hours      = 1
  warn_every_hours           = 1
  active_session_limit_hours = 4
}

validation = {
  required_policies = []
  applications = [
    { name = "Microsoft Edge", path = "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe" },
  ]

  # Your own scripts from the validation folder. See docs/validation.md. Test runs the templates, one of each kind.
  scripts = [
    { name = "Print service", file = "templates/Host.ps1", run_on = "host", settings = { SERVICE = "DoesNotExist" } },
    { name = "VM size", file = "templates/Runner.ps1", run_on = "runner", settings = { EXPECTED_SIZE = "Standard_B2as_v2" } },
    { name = "Desktop web page", file = "templates/runner.sh", run_on = "runner", settings = { URL = "https://windows.cloud.microsoft" } },
  ]
}
