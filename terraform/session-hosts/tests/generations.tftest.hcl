# Plans against fake providers. No access to Azure.

mock_provider "azurerm" {}
mock_provider "azapi" {}
mock_provider "random" {}

override_data {
  target = data.terraform_remote_state.infrastructure
  values = {
    outputs = {
      hosts_subnet_id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/s"
      key_vault_id            = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.KeyVault/vaults/kv"
      profile_share_path      = "\\\\st.file.core.windows.net\\profiles"
      data_collection_rule_id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Insights/dataCollectionRules/d"
    }
  }
}

variables {
  azure       = { tenant_id = "00000000-0000-0000-0000-000000000001", subscription_id = "00000000-0000-0000-0000-000000000000", deploy_client_id = "x", plan_client_id = "x" }
  state       = { resource_group = "rg", storage_account = "st", container = "c" }
  environment = "full"
  location    = "australiaeast"
  prefix      = "abcdef"
}

run "two_generations_side_by_side" {
  command = plan
  variables {
    active_generation = "green"
    session_hosts = {
      blue  = { image_version = "2026.11.1", count = 2 }
      green = { image_version = "2026.12.2", count = 4 }
    }
  }

  assert {
    condition     = length(output.hosts) == 6 && length([for g in values(output.hosts) : g if g == "green"]) == 4
    error_message = "Both generations must exist at the same time."
  }
  assert {
    condition     = alltrue([for name in keys(output.hosts) : length(name) <= 15 && startswith(name, "abcdeff")])
    error_message = "Host names must fit Windows' 15-character limit and show the environment."
  }
}

run "marketplace_image_without_extras" {
  command = plan
  variables {
    image    = { source = "marketplace" }
    features = { intune = false, fslogix = false, monitoring = false, zone_redundant = false }
    session_hosts = {
      blue  = { image_version = "26200.9445.260905", count = 1 }
      green = { image_version = "", count = 0 }
    }
  }

  assert {
    condition     = length(output.hosts) == 1
    error_message = "There must be one host."
  }
}

run "empty_active_generation_is_refused" {
  command = plan
  variables {
    active_generation = "green"
    session_hosts = {
      blue  = { image_version = "2026.11.1", count = 2 }
      green = { image_version = "2026.12.2", count = 0 }
    }
  }
  expect_failures = [terraform_data.rollout_is_valid]
}
