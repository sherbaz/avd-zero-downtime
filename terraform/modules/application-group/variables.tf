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

variable "host_pool_id" {
  type = string
}

variable "users_group_object_id" {
  description = "Empty means nobody is assigned."
  type        = string
}
