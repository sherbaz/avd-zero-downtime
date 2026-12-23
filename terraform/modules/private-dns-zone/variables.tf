variable "resource_group_id" {
  type = string
}

variable "virtual_network_id" {
  description = "The network whose hosts use the zone."
  type        = string
}

variable "tags" {
  type = map(string)
}
