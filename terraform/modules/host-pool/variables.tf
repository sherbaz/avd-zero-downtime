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

variable "single_sign_on" {
  type = bool
}

variable "log_analytics" {
  description = "Where the host pool's logs go. Null means nowhere."
  type        = object({ workspace_id = string })
}
