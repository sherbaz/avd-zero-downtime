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

    # Set these to true when you made them yourself. The setup script then leaves their settings alone.
    use_existing_resource_group  = optional(bool, false)
    use_existing_storage_account = optional(bool, false)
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

variable "existing" {
  description = "What is already there, under the names in the gallery setting. With use = true it is never changed or deleted."
  type = object({
    resource_group   = optional(object({ use = optional(bool, false) }), {})
    gallery          = optional(object({ use = optional(bool, false) }), {})
    image_definition = optional(object({ use = optional(bool, false) }), {})
  })
  default = {}

  validation {
    condition     = (!var.existing.gallery.use || var.existing.resource_group.use) && (!var.existing.image_definition.use || var.existing.gallery.use)
    error_message = "An existing image definition is in an existing gallery, which is in an existing resource group. Set use = true for those too."
  }
}

variable "role_assignments" {
  description = "With create = false the code leaves the role to you."
  type = object({
    # What the pipeline needs. Assigned by the setup script.
    pipeline_identities = optional(object({ create = optional(bool, true) }), {})

    # Deploy identities in other subscriptions that create hosts from these images, by object ID.
    gallery_readers = optional(object({ create = optional(bool, true), principal_ids = optional(list(string), []) }), {})
  })
  default = {}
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
