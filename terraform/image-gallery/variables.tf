# Values come from config/common.tfvars and config/images.tfvars.

variable "environment" {
  description = "Always \"images\"."
  type        = string
}

variable "enabled" {
  description = "Whether the pipeline deploys the gallery and builds images. The setup script turns it on."
  type        = bool
  default     = false
}

variable "prefix" {
  description = "Short name at the start of resource names."
  type        = string
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "tags" {
  description = "Extra tags for every resource."
  type        = map(string)
  default     = {}
}

variable "azure" {
  description = "Where to deploy, and which identities GitHub signs in with. The setup script fills this in. None of it is secret."
  type = object({
    tenant_id        = string
    subscription_id  = string
    deploy_client_id = string
    plan_client_id   = string
  })
}

variable "state" {
  description = "Where Terraform keeps its state. The setup script creates it."
  type = object({
    resource_group  = string
    storage_account = string
    container       = string
  })
}

variable "gallery" {
  description = "The shared image gallery."
  type = object({
    subscription_id = optional(string, "")
    resource_group  = optional(string, "rg-avd-images")
    name            = optional(string, "galavd")
    definition      = optional(string, "win11-avd")
  })
  default = {}
}

variable "gallery_reader_principal_ids" {
  description = "Object IDs of deploy identities in other subscriptions that create hosts from these images."
  type        = list(string)
  default     = []
}

variable "image_build" {
  description = "The Microsoft image to start from, and the temporary VM that builds the new one. Read by the scripts."
  type = object({
    publisher                = optional(string, "MicrosoftWindowsDesktop")
    offer                    = optional(string, "windows-11")
    sku                      = optional(string, "win11-25h2-avd")
    vm_size                  = optional(string, "Standard_D4as_v5")
    replication_storage_type = optional(string, "Standard_ZRS")
  })
  default = {}
}
