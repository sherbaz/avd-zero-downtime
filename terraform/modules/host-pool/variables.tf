variable "name" {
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

variable "max_sessions" {
  description = "Users per host."
  type        = number
}

variable "time_zone" {
  description = "Windows name of the time zone for the updates of the AVD agent."
  type        = string
}

variable "single_sign_on" {
  type = bool
}

variable "log_analytics" {
  description = "Where the host pool's logs go. Null means nowhere."
  type        = object({ workspace_id = string })
}
