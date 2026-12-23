mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
      tenant_id       = "00000000-0000-0000-0000-000000000000"
    }
  }
}
mock_provider "azapi" {}
mock_provider "random" {}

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

run "two_generations_side_by_side" {
  command = plan
  variables { environment = "full" }

  assert {
    condition     = length(output.hosts) == 6 && length([for g in values(output.hosts) : g if g == "green"]) == 4
    error_message = "Both generations must exist at the same time."
  }
  assert {
    condition     = alltrue([for name in keys(output.hosts) : length(name) <= 15])
    error_message = "Host names must fit Windows' 15-character limit."
  }
}

run "marketplace_image_without_gallery" {
  command = plan
  variables { environment = "small" }

  assert {
    condition     = length(output.hosts) == 1
    error_message = "The small environment must have one host."
  }
}
