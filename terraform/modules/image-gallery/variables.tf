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

variable "definition" {
  type = string
}

variable "publisher" {
  type = string
}

variable "reader_principal_ids" {
  type = list(string)
}
