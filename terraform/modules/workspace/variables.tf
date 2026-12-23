variable "existing_id" {
  description = "Resource ID of a workspace that is already there. Null creates one."
  type        = string
}

variable "name" {
  type = string
}

variable "friendly_name" {
  type = string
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

variable "application_group_ids" {
  description = "Application groups to show in this workspace."
  type        = map(string)
}
