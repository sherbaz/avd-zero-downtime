# Existing resources, role assignments and shared storage. Plans against fake providers. No access to Azure.

mock_provider "azurerm" {
  mock_resource "azurerm_resource_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/new" }
  }
  mock_data "azurerm_resource_group" {
    defaults = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/existing" }
  }
}
mock_provider "azapi" {
  mock_data "azapi_resource" {
    defaults = {
      id       = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/corp/subnets/found"
      location = "australiaeast"
      output   = { properties = { delegations = [], serviceEndpoints = [] } }
    }
  }
}
mock_provider "random" {}

variables {
  azure                 = { tenant_id = "00000000-0000-0000-0000-000000000001", subscription_id = "00000000-0000-0000-0000-000000000000", deploy_client_id = "x", plan_client_id = "x" }
  state                 = { resource_group = "rg", storage_account = "st", container = "c" }
  environment           = "full"
  location              = "australiaeast"
  prefix                = "tst"
  users_group_object_id = "11111111-1111-1111-1111-111111111111"
}

run "everything_existing" {
  command = plan
  variables {
    features = { shared_storage = true }
    existing = {
      platform_resource_group = { use = true, name = "corp-platform" }
      avd_resource_group      = { use = true, name = "corp-avd" }
      hosts_resource_group    = { use = true, name = "corp-hosts" }
      virtual_network         = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/corp" }
      hosts_subnet            = { use = true, name = "hosts" }
      private_endpoint_subnet = { use = true, name = "endpoints" }
      private_dns_zone        = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/dns/providers/Microsoft.Network/privateDnsZones/privatelink.file.core.windows.net" }
      log_analytics_workspace = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/ops/providers/Microsoft.OperationalInsights/workspaces/corp-logs" }
      key_vault               = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/sec/providers/Microsoft.KeyVault/vaults/corp-kv" }
      profile_storage         = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/sto/providers/Microsoft.Storage/storageAccounts/corpprofiles" }
      shared_storage          = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/sto/providers/Microsoft.Storage/storageAccounts/corpshared" }
      avd_workspace           = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/avd/providers/Microsoft.DesktopVirtualization/workspaces/corp-ws" }
    }
  }

  assert {
    condition = alltrue([
      length(module.key_vault) == 0,
      length(module.profile_storage) == 0,
      length(module.shared_storage) == 0,
      length(module.private_dns_zone) == 0,
      module.platform_group.created == false,
      module.avd_group.created == false,
      module.hosts_group.created == false,
      length(module.network.created) == 0,
      module.monitoring[0].workspace_created == false,
      module.workspace.created == false,
    ])
    error_message = "Nothing that is already there may be created again."
  }
  assert {
    condition     = output.hosts_resource_group == "corp-hosts" && local.log_analytics_id == var.existing.log_analytics_workspace.id && output.key_vault_id == var.existing.key_vault.id
    error_message = "The hosts and the scripts must use the existing resources."
  }
  assert {
    condition     = output.profile_share_path == "\\\\corpprofiles.file.core.windows.net\\profiles" && output.shared_drives["S"] == "\\\\corpshared.file.core.windows.net\\shared"
    error_message = "The share paths must point to the existing accounts."
  }
  assert {
    condition     = !contains(keys(module.role), "vm_user_login") && !contains(keys(module.role), "vm_admin_login")
    error_message = "In an existing resource group, sign-in roles must not cover the whole group."
  }
}

# New subnets in an existing network, with the security group and outbound route of the network team.
run "new_subnets_in_an_existing_network" {
  command = plan
  variables {
    existing = {
      virtual_network        = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/virtualNetworks/corp" }
      network_security_group = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/networkSecurityGroups/corp" }
      nat_gateway            = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/natGateways/corp" }
      route_table            = { use = true, id = "/subscriptions/99999999-9999-9999-9999-999999999999/resourceGroups/net/providers/Microsoft.Network/routeTables/corp" }
    }
  }

  assert {
    condition     = toset(module.network.created) == toset(["hosts_subnet", "endpoint_subnet"])
    error_message = "Only the two subnets may be created."
  }
}

run "one_of_each_kind_is_new_by_default" {
  command = plan

  assert {
    condition     = toset(module.network.created) == toset(["virtual_network", "hosts_subnet", "endpoint_subnet", "security_group", "nat_gateway"])
    error_message = "Without existing resources, the whole network must be created."
  }
}

run "missing_or_wrong_id_is_refused" {
  command = plan
  variables {
    existing = { key_vault = { use = true, id = "corp-kv" } }
  }
  expect_failures = [var.existing]
}

run "subnet_without_its_network_is_refused" {
  command = plan
  variables {
    existing = { hosts_subnet = { use = true, name = "hosts" } }
  }
  expect_failures = [var.existing]
}

run "roles_can_be_skipped_or_given_to_other_groups" {
  command = plan
  variables {
    features = { shared_storage = true }
    role_assignments = {
      desktop_users    = { create = false }
      profile_users    = { group_ids = ["22222222-2222-2222-2222-222222222222", "33333333-3333-3333-3333-333333333333"] }
      password_readers = { group_ids = ["44444444-4444-4444-4444-444444444444"] }
    }
  }

  assert {
    condition = alltrue([
      length(module.role["desktop_users"].assigned) == 0,
      length(module.role["profile_users"].assigned) == 2,
      module.role["vm_user_login"].assigned == ["11111111-1111-1111-1111-111111111111"],
      module.role["shared_storage_users"].assigned == ["11111111-1111-1111-1111-111111111111"],
      module.role["password_readers"].assigned == ["44444444-4444-4444-4444-444444444444"],
      length(module.role["vm_admin_login"].assigned) == 0,
    ])
    error_message = "Roles for users default to the users group, roles for administrators to nobody, and create = false assigns nothing."
  }
}

run "single_users_without_a_group" {
  command = plan
  variables {
    users_group_object_id = ""
    users_object_ids      = ["55555555-5555-5555-5555-555555555555"]
    role_assignments      = { profile_users = { create = false } }
  }

  assert {
    condition = alltrue([
      module.role["desktop_users"].assigned == ["55555555-5555-5555-5555-555555555555"],
      module.role["vm_user_login"].assigned == ["55555555-5555-5555-5555-555555555555"],
      length(module.role["profile_users"].assigned) == 0,
      length(module.role["vm_admin_login"].assigned) == 0,
      length(module.role["password_readers"].assigned) == 0,
    ])
    error_message = "Single users must get the roles for users, never those for administrators."
  }
}

run "shared_storage" {
  command = plan
  variables {
    features       = { fslogix = false, shared_storage = true }
    shared_storage = { shares = { apps = { drive_letter = "T" }, data = { drive_letter = "U", quota_gb = 500 } } }
  }

  assert {
    condition     = length(module.shared_storage) == 1 && length(module.profile_storage) == 0 && length(module.private_dns_zone) == 1 && toset(keys(output.shared_drives)) == toset(["T", "U"])
    error_message = "Shared storage must work without profiles."
  }
}

run "one_drive_letter_for_two_things_is_refused" {
  command = plan
  variables {
    hosts = { data_disks = [{ drive_letter = "S", size_gb = 64 }] }
  }
  expect_failures = [var.shared_storage]
}
