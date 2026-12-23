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
  description = "Null when no private endpoint is needed."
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
  description = "Lets the hosts reach the file shares when private networking is off."
  type        = bool
}

variable "existing" {
  description = "Network resources that are already there. See the variable with this name in ../../infrastructure."
  type = object({
    virtual_network         = object({ use = bool, id = string })
    hosts_subnet            = object({ use = bool, name = string })
    private_endpoint_subnet = object({ use = bool, name = string })
    network_security_group  = object({ use = bool, id = string })
    nat_gateway             = object({ use = bool, id = string })
    route_table             = object({ use = bool, id = string })
  })
}
