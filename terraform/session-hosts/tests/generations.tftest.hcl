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
      shared_drives           = { S = "\\\\st.file.core.windows.net\\shared" }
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
    condition     = length(output.hosts) == 1 && alltrue([for h in module.host : h.entra_joined])
    error_message = "There must be one host, and it must join Entra ID."
  }
}

run "without_a_directory_join" {
  command = plan
  variables {
    features      = { entra_join = false, intune = false, fslogix = false, single_sign_on = false }
    session_hosts = { blue = { image_version = "2026.11.1", count = 1 }, green = { image_version = "", count = 0 } }
  }

  assert {
    condition     = length(module.host) == 1 && alltrue([for h in module.host : !h.entra_joined])
    error_message = "The host must be created without the extension that joins it."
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

run "passwords_disks_and_shared_drives" {
  command = plan
  variables {
    hosts         = { data_disks = [{ drive_letter = "F", size_gb = 128 }, { drive_letter = "G", size_gb = 64, type = "StandardSSD_LRS", label = "Apps" }] }
    session_hosts = { blue = { image_version = "2026.11.1", count = 2 }, green = { image_version = "", count = 0 } }
  }

  assert {
    condition     = length(distinct([for h in module.host : h.password_secret_id])) == 2 && alltrue([for name, h in module.host : endswith(h.password_secret_id, "/vaults/kv/secrets/${name}-admin-password")])
    error_message = "Every host needs its own password in the Key Vault."
  }
  assert {
    condition     = alltrue([for h in module.host : h.setup.DataDisks == "F=128=Data;G=64=Apps" && h.setup.SharedDrives == "S=\\\\st.file.core.windows.net\\shared"])
    error_message = "The host must be told which drives to make."
  }
  assert {
    condition     = alltrue([for h in module.host : length(h.login_groups) == 0])
    error_message = "Sign-in roles are on the resource group, unless that group is an existing one."
  }
}

run "sign_in_roles_per_host_in_an_existing_group" {
  command = plan
  variables {
    users_group_object_id = "11111111-1111-1111-1111-111111111111"
    users_object_ids      = ["55555555-5555-5555-5555-555555555555"]
    existing              = { hosts_resource_group = { use = true, name = "corp-hosts" } }
    session_hosts         = { blue = { image_version = "2026.11.1", count = 1 }, green = { image_version = "", count = 0 } }
  }

  assert {
    condition     = alltrue([for h in module.host : h.login_groups["Virtual Machine User Login"] == ["11111111-1111-1111-1111-111111111111", "55555555-5555-5555-5555-555555555555"]])
    error_message = "Users must be able to sign in to the hosts, and only to those."
  }
}
