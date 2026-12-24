variable "name" {
  description = "Computer name and VM name, at most 15 characters."
  type        = string

  validation {
    condition     = length(var.name) <= 15
    error_message = "Windows computer names can have at most 15 characters."
  }
}

variable "generation" {
  description = "\"blue\" or \"green\"."
  type        = string
}

variable "zone" {
  description = "Availability zone, or null."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "exclusion_tag" {
  description = "Autoscale leaves hosts with this tag alone. New hosts start with it."
  type        = string
}

variable "subnet_id" {
  type = string
}

variable "size" {
  description = "The hosts setting from config/."
  type = object({
    vm_size              = string
    os_disk_type         = string
    os_disk_size_gb      = number
    trusted_launch       = bool
    encryption_at_host   = bool
    admin_username       = string
    time_zone            = string
    disconnected_timeout = number
    data_disks = list(object({
      drive_letter = string
      size_gb      = number
      type         = string
      caching      = string
      label        = string
    }))
  })
}

variable "image" {
  description = "The image version, and either the gallery image or the marketplace image it belongs to."
  type = object({
    version           = string
    gallery_image_id  = string
    marketplace_image = object({ publisher = string, offer = string, sku = string })
  })
}

variable "entra_join" {
  description = "Whether the host joins Entra ID. Users cannot connect to a host that is not joined."
  type        = bool
}

variable "intune" {
  type = bool
}

variable "monitoring" {
  type = bool
}

variable "data_collection_rule_id" {
  description = "Empty when monitoring is off."
  type        = string
}

variable "profile_share_path" {
  description = "Empty when FSLogix is off."
  type        = string
}

variable "profile_size_mb" {
  type = number
}

variable "shared_drives" {
  description = "Path of each shared drive, by drive letter."
  type        = map(string)
}

variable "key_vault_id" {
  description = "Where the host's administrator password is kept."
  type        = string
}

variable "host_pool" {
  description = "Name of the host pool. The scripts only touch machines that carry it as a tag."
  type        = string
}

variable "logins" {
  description = "Entra groups and users per sign-in role, when the roles are assigned on the host itself."
  type        = map(object({ group_ids = list(string), user_ids = list(string) }))
}

variable "registration_token" {
  type      = string
  sensitive = true
}
