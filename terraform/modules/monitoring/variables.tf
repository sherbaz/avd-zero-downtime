variable "workspace_name" {
  type = string
}

variable "rule_name" {
  type = string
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

variable "use_existing" {
  description = "True when the workspace is already there."
  type        = bool
}

variable "existing_workspace_id" {
  type = string
}
