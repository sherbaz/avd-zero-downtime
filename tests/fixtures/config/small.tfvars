environment = "small"
enabled     = true

azure = {
  tenant_id        = "00000000-0000-0000-0000-000000000001"
  subscription_id  = "00000000-0000-0000-0000-000000000000"
  deploy_client_id = "00000000-0000-0000-0000-000000000002"
  plan_client_id   = "00000000-0000-0000-0000-000000000003"
}

state = {
  resource_group  = "rg"
  storage_account = "st"
  container       = "c"
}

allow_destroy = true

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

image = { source = "marketplace" }

# Fast, so the rollout tests take seconds.
rollout = {
  validation_timeout_minutes = 0.05
  canary_watch_minutes       = 0
  rollback_window_hours      = 0
  warn_every_hours           = 0
  active_session_limit_hours = 72
}
