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

variable "use_existing" {
  description = "True when the gallery is already there."
  type        = bool
}

variable "use_existing_definition" {
  description = "True when the image definition is already there."
  type        = bool
}
