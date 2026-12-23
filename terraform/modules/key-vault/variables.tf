variable "name" {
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

variable "tenant_id" {
  type = string
}

variable "purge_protection" {
  description = "Once on, Azure never lets it be turned off."
  type        = bool
}
