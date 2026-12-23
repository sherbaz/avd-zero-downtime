variable "scope" {
  description = "Resource ID on which the role applies."
  type        = string
}

variable "role" {
  description = "Name of a built-in role. The setup script lists the roles that the pipeline may assign."
  type        = string
}

variable "group_ids" {
  description = "Object IDs of Entra groups. Empty means that nothing is assigned."
  type        = list(string)
}
