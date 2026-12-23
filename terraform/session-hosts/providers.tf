terraform {
  required_version = "~> 1.17.0"

  required_providers {
    # The Azure Verified Modules for AVD do not support version 5 yet.
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.81"
    }
    azapi = {
      source  = "azure/azapi"
      version = "~> 2.14"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }

  # Values come from config/<environment>.tfvars through the pipeline.
  backend "azurerm" {
    use_azuread_auth = true
  }
}

provider "azurerm" {
  subscription_id     = var.azure.subscription_id
  tenant_id           = var.azure.tenant_id
  storage_use_azuread = true

  # The setup script registers the resource providers.
  resource_provider_registrations = "none"

  features {}
}

provider "azapi" {
  subscription_id = var.azure.subscription_id
  tenant_id       = var.azure.tenant_id
}
