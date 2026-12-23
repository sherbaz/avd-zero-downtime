mock_provider "azurerm" {}

override_data {
  target = data.terraform_remote_state.platform
  values = {
    outputs = {
      hosts_subnet_id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/v/subnets/s"
      profile_share_path        = "\\\\st.file.core.windows.net\\profiles"
      log_analytics_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.OperationalInsights/workspaces/w"
      log_analytics_customer_id = "x"
      data_collection_rule_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Insights/dataCollectionRules/d"
    }
  }
}

variables {
  environments_path = "../../tests/fixtures/environments"
}

run "everything_on" {
  command = plan
  variables { environment = "full" }

  assert {
    condition     = !azurerm_virtual_desktop_scaling_plan.avd[0].schedule[0].ramp_down_force_logoff_users
    error_message = "Autoscale must never sign users out."
  }
  assert {
    condition     = azurerm_virtual_desktop_scaling_plan.avd[0].exclusion_tag == "avd-autoscale-exclude"
    error_message = "Autoscale must skip hosts that carry the exclusion tag."
  }
  assert {
    condition     = strcontains(azurerm_virtual_desktop_host_pool.avd.custom_rdp_properties, "enablerdsaadauth:i:1")
    error_message = "Single sign-on must be on."
  }
}

run "everything_off" {
  command = plan
  variables { environment = "small" }

  assert {
    condition     = length(azurerm_virtual_desktop_scaling_plan.avd) == 0 && length(azurerm_monitor_diagnostic_setting.host_pool) == 0
    error_message = "Autoscale and monitoring must be off."
  }
  assert {
    condition     = length(azurerm_role_assignment.desktop_users) == 0
    error_message = "Without a user group there must be no user assignment."
  }
}
