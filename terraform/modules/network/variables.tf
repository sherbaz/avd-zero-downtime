variable "name" {
  type = string
}

variable "suffix" {
  description = "End of the names of the other network resources."
  type        = string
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

variable "address_space" {
  type = string
}

variable "hosts_subnet" {
  type = string
}

variable "private_endpoint_subnet" {
  description = "Null when private networking is off."
  type        = string
}

variable "dns_servers" {
  description = "Empty means Azure's own DNS."
  type        = list(string)
}

variable "hub_vnet_id" {
  description = "Empty means no peering."
  type        = string
}

variable "nat_gateway" {
  type = bool
}

variable "storage_service_endpoint" {
  description = "Lets the hosts reach profile storage when private networking is off."
  type        = bool
}
