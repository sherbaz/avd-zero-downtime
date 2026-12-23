variable "name" {
  description = "Storage account name, unique in all of Azure."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.name))
    error_message = "A storage account name has 3 to 24 lowercase letters and digits."
  }
}

variable "resource_group_id" {
  type = string
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}

variable "share_name" {
  type = string
}

variable "share_quota_gb" {
  type = number
}

variable "soft_delete_days" {
  type = number
}

variable "zone_redundant" {
  type = bool
}

variable "private_networking" {
  type = bool
}

variable "virtual_network_id" {
  type = string
}

variable "hosts_subnet_id" {
  type = string
}

variable "endpoint_subnet_id" {
  description = "Null when private networking is off."
  type        = string
}

variable "users_group_object_id" {
  description = "Empty means nobody gets access."
  type        = string
}
