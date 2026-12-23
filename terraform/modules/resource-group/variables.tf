variable "name" {
  type = string
}

variable "use_existing" {
  description = "True when the group is already there. It is then never changed or deleted."
  type        = bool
}

variable "location" {
  type = string
}

variable "tags" {
  type = map(string)
}
