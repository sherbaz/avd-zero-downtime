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

variable "image_version" {
  description = "Gallery image version or marketplace image version."
  type        = string
}

variable "zone" {
  description = "Availability zone, or null."
  type        = string
}

variable "settings" {
  description = "Output of the settings module."
  type        = any
}

variable "image_definition_id" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "profile_share_path" {
  type = string
}

variable "data_collection_rule" {
  type = string
}

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "registration_token" {
  type      = string
  sensitive = true
}
