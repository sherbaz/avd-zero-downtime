# Every setting an environment can have, with its default. Values come from config/*.tfvars.
# session-hosts/variables.tf is an identical copy, because both stacks read the same files. A test checks this.

# --- Identity of the environment ---------------------------------------------------------------

variable "environment" {
  description = "Name of the environment. Must match the file name under config/."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,7}$", var.environment))
    error_message = "environment must be 2 to 8 lowercase letters or digits, starting with a letter."
  }
}

variable "enabled" {
  description = "Whether the pipeline deploys this environment. The setup script turns it on."
  type        = bool
  default     = false
}

variable "prefix" {
  description = "Short name at the start of every resource name."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,5}$", var.prefix))
    error_message = "prefix must be 2 to 6 lowercase letters or digits, starting with a letter."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
}

variable "tags" {
  description = "Extra tags for every resource."
  type        = map(string)
  default     = {}
}

variable "azure" {
  description = "Where to deploy, and which identities GitHub signs in with. The setup script fills this in. None of it is secret."
  type = object({
    tenant_id        = string
    subscription_id  = string
    deploy_client_id = string
    plan_client_id   = string
  })
}

variable "state" {
  description = "Where Terraform keeps its state. The setup script creates it."
  type = object({
    resource_group  = string
    storage_account = string
    container       = string
  })
}

variable "approvers" {
  description = "GitHub users, or teams as organisation/team, that approve a change. The setup script sets them in GitHub."
  type        = list(string)
  default     = []

  validation {
    condition     = length(var.approvers) <= 6
    error_message = "GitHub allows at most six approvers. Use a team for more people."
  }
}

variable "allow_destroy" {
  description = "Whether the Destroy workflow may delete the environment."
  type        = bool
  default     = false
}

# --- Features ----------------------------------------------------------------------------------

variable "features" {
  description = "Feature switches. A switch that is left out is on. See locals.tf for the list."
  type        = map(bool)
  default     = {}

  validation {
    condition = length(setsubtract(keys(var.features), [
      "intune", "fslogix", "private_networking", "nat_gateway", "zone_redundant", "scaling_plan", "monitoring", "single_sign_on",
    ])) == 0
    error_message = "features contains a switch that does not exist."
  }
}

# --- Users, network and hosts ------------------------------------------------------------------

variable "users_group_object_id" {
  description = "Object ID of the Entra group whose members get a desktop. Empty means nobody is assigned."
  type        = string
  default     = ""

  validation {
    condition     = var.users_group_object_id == "" || can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", lower(var.users_group_object_id)))
    error_message = "users_group_object_id must be the group's object ID, or empty."
  }
}

variable "network" {
  description = "Address ranges, DNS servers and the optional hub network."
  type = object({
    address_space           = optional(string, "10.60.0.0/22")
    hosts_subnet            = optional(string, "10.60.0.0/23")
    private_endpoint_subnet = optional(string, "10.60.2.0/27")
    dns_servers             = optional(list(string), [])
    hub_vnet_id             = optional(string, "")
  })
  default = {}
}

variable "hosts" {
  description = "Size and behaviour of a session host."
  type = object({
    vm_size              = optional(string, "Standard_D4as_v5")
    max_sessions         = optional(number, 10)
    os_disk_type         = optional(string, "Premium_LRS")
    os_disk_size_gb      = optional(number, 128)
    trusted_launch       = optional(bool, true)
    encryption_at_host   = optional(bool, false)
    admin_username       = optional(string, "avdlocaladmin")
    time_zone            = optional(string, "UTC")
    disconnected_timeout = optional(number, 8) # hours before a disconnected session is signed out
  })
  default = {}

  validation {
    condition     = var.hosts.disconnected_timeout >= 1
    error_message = "hosts.disconnected_timeout must be at least 1 hour."
  }
}

variable "image" {
  description = "Where new hosts get their image: \"gallery\" for images built by this repository, \"marketplace\" for a Microsoft image."
  type = object({
    source    = optional(string, "gallery")
    publisher = optional(string, "MicrosoftWindowsDesktop")
    offer     = optional(string, "windows-11")
    sku       = optional(string, "win11-25h2-avd")
  })
  default = {}

  validation {
    condition     = contains(["gallery", "marketplace"], var.image.source)
    error_message = "image.source must be \"gallery\" or \"marketplace\"."
  }
}

variable "gallery" {
  description = "The shared image gallery. Leave subscription_id empty when it is in the environment's own subscription."
  type = object({
    subscription_id = optional(string, "")
    resource_group  = optional(string, "rg-avd-images")
    name            = optional(string, "galavd")
    definition      = optional(string, "win11-avd")
  })
  default = {}
}

variable "profiles" {
  description = "FSLogix profile storage."
  type = object({
    share_quota_gb       = optional(number, 1024)
    profile_size_mb      = optional(number, 30000)
    soft_delete_days     = optional(number, 14)
    storage_account_name = optional(string, "")
  })
  default = {}
}

variable "scaling" {
  description = "Autoscale schedule. It never signs users out."
  type = object({
    time_zone              = optional(string, "UTC")
    ramp_up_start          = optional(string, "07:00")
    peak_start             = optional(string, "09:00")
    ramp_down_start        = optional(string, "17:00")
    off_peak_start         = optional(string, "19:00")
    minimum_hosts_percent  = optional(number, 25)
    capacity_threshold     = optional(number, 60)
    ramp_down_threshold    = optional(number, 90)
    ramp_down_wait_minutes = optional(number, 30)
  })
  default = {}
}

# --- Patching ----------------------------------------------------------------------------------

variable "rollout" {
  description = "Timing of a rollout. Read by the scripts."
  type = object({
    validation_timeout_minutes = optional(number, 120)
    canary_watch_minutes       = optional(number, 30)
    rollback_window_hours      = optional(number, 48)
    warn_every_hours           = optional(number, 12)
    active_session_limit_hours = optional(number, 72)
  })
  default = {}
}

variable "validation" {
  description = "What a new host must have before users are let in. Read by the scripts."
  type = object({
    required_policies = optional(list(string), [])
    applications = optional(list(object({
      name         = string
      path         = string
      test_command = optional(string)
    })), [])
  })
  default = {}
}

variable "active_generation" {
  description = "The generation that takes new users. Set by the pipeline in config/<environment>.hosts.tfvars.json."
  type        = string
  default     = "blue"
}

variable "session_hosts" {
  description = "Image version and number of hosts per generation. Set by the pipeline in config/<environment>.hosts.tfvars.json."
  type = map(object({
    image_version = string
    count         = number
  }))
  default = {
    blue  = { image_version = "", count = 0 }
    green = { image_version = "", count = 0 }
  }

  validation {
    condition     = length(var.session_hosts) == 2 && alltrue([for name in ["blue", "green"] : contains(keys(var.session_hosts), name)])
    error_message = "session_hosts must contain exactly \"blue\" and \"green\"."
  }

  validation {
    condition     = alltrue([for g in values(var.session_hosts) : g.count >= 0 && g.count <= 99])
    error_message = "count must be between 0 and 99."
  }
}
