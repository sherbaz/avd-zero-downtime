# Test: the first environment to get every change. Small, cheap, and with every extra switched off.

environment = "test"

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
  container       = "tfstate-test"
}

# Object ID of the Entra group whose members get a desktop. Empty means nobody is assigned.
users_group_object_id = ""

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
}

network = {
  address_space           = "10.60.0.0/22"
  hosts_subnet            = "10.60.0.0/23"
  private_endpoint_subnet = "10.60.2.0/27"
}

# A Microsoft image, so no image has to be built first. Change source to "gallery" to test your own images here.
image = {
  source    = "marketplace"
  publisher = "MicrosoftWindowsDesktop"
  offer     = "windows-11"
  sku       = "win11-25h2-avd"
}

hosts = {
  vm_size              = "Standard_D2as_v5"
  max_sessions         = 4
  os_disk_type         = "StandardSSD_LRS"
  time_zone            = "AUS Eastern Standard Time"
  disconnected_timeout = 1
}

rollout = {
  validation_timeout_minutes = 45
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
}
