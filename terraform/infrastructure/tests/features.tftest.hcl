# Plans against fake providers. No access to Azure.

mock_provider "azurerm" {
  mock_resource "azurerm_resource_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg" }
  }
}
mock_provider "azapi" {}
mock_provider "random" {}

variables {
  azure    = { tenant_id = "00000000-0000-0000-0000-000000000001", subscription_id = "00000000-0000-0000-0000-000000000000", deploy_client_id = "x", plan_client_id = "x" }
  state    = { resource_group = "rg", storage_account = "st", container = "c" }
  location = "australiaeast"
  prefix   = "tst"
}

run "everything_on" {
  command = plan
  variables {
    environment           = "full"
    users_group_object_id = "11111111-1111-1111-1111-111111111111"
  }

  assert {
    condition = alltrue([
      length(module.scaling_plan) == 1,
      length(module.monitoring) == 1,
      length(module.profile_storage) == 1,
      length(module.role["vm_user_login"].assigned) == 1,
      length(module.shared_storage) == 0,
    ])
    error_message = "Every feature except shared storage is on unless it is switched off."
  }
  assert {
    condition     = local.names.host_prefix == "tstf"
    error_message = "Computer names must show the environment, because Entra ID refuses duplicates."
  }
}

run "everything_off" {
  command = plan
  variables {
    environment = "small"
    features = {
      intune         = false, fslogix = false, private_networking = false, nat_gateway = false
      zone_redundant = false, scaling_plan = false, monitoring = false, single_sign_on = false
    }
  }

  assert {
    condition = alltrue([
      length(module.scaling_plan) == 0,
      length(module.monitoring) == 0,
      length(module.profile_storage) == 0,
      module.network.private_endpoint_subnet_id == null,
      length(module.role["vm_user_login"].assigned) == 0,
    ])
    error_message = "A small environment must create none of the optional parts."
  }
  assert {
    condition     = output.profile_share_path == "" && output.data_collection_rule_id == ""
    error_message = "Outputs of switched-off features must be empty."
  }
}

# Profiles without private networking: the hosts' subnet must be let in.
run "profiles_without_private_networking" {
  command = plan
  variables {
    environment = "mixed"
    features    = { private_networking = false }
  }

  assert {
    condition     = length(module.profile_storage) == 1 && module.network.private_endpoint_subnet_id == null
    error_message = "Profile storage must work without private networking."
  }
}

run "features_that_need_a_joined_host_are_refused" {
  command = plan
  variables {
    environment = "small"
    features    = { entra_join = false, intune = false, single_sign_on = false }
  }
  expect_failures = [var.features]
}

run "production_without_a_join_is_refused" {
  command = plan
  variables {
    environment = "prod"
    features    = { entra_join = false, intune = false, fslogix = false, single_sign_on = false }
  }
  expect_failures = [var.features]
}

run "sh_script_on_a_host_is_refused" {
  command = plan
  variables {
    environment = "script"
    validation  = { scripts = [{ name = "a", file = "a.sh" }] }
  }
  expect_failures = [var.validation]
}

run "script_outside_the_folder_is_refused" {
  command = plan
  variables {
    environment = "script"
    validation  = { scripts = [{ name = "a", file = "../a.ps1" }] }
  }
  expect_failures = [var.validation]
}

run "misspelled_switch_is_refused" {
  command = plan
  variables {
    environment = "typo"
    features    = { intunes = false }
  }
  expect_failures = [var.features]
}
