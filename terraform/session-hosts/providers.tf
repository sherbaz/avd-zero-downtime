terraform {
  required_version = "~> 1.17.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16.0"
    }
    azapi = {
      source  = "azure/azapi"
      version = "~> 2.14.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9.0"
    }
  }

  # Values come from the workflow: resource group, account and container of the state store.
  backend "azurerm" {
    use_azuread_auth = true
  }
}

provider "azurerm" {
  # Entra ID only. No storage account keys are used by Terraform.
  storage_use_azuread = true

  features {
    storage {
      # The profile share is not reachable from GitHub, so manage it through Azure Resource Manager only.
      data_plane_available = false
    }
  }
}

variable "environment" {
  description = "Folder name under environments/."
  type        = string
}

variable "environments_path" {
  description = "Folder that holds the environments. Only the tests change it."
  type        = string
  default     = "../../environments"
}

module "settings" {
  source            = "../modules/settings"
  environment       = var.environment
  environments_path = var.environments_path
}

locals {
  s = module.settings.settings
}
