terraform {
  required_version = "~> 1.17.0"

  required_providers {
    azapi = {
      source  = "azure/azapi"
      version = "~> 2.14"
    }
  }
}
