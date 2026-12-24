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

    # Set these to true when you made them yourself. The setup script then leaves their settings alone.
    use_existing_resource_group  = optional(bool, false)
    use_existing_storage_account = optional(bool, false)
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
  description = "Feature switches. A switch that is left out has the default in locals.tf."
  type        = map(bool)
  default     = {}

  validation {
    condition = length(setsubtract(keys(var.features), [
      "intune", "fslogix", "private_networking", "nat_gateway", "zone_redundant", "scaling_plan", "monitoring", "single_sign_on",
      "shared_storage", "entra_join",
    ])) == 0
    error_message = "features contains a switch that does not exist."
  }
  validation {
    # The defaults here are the ones in locals.tf.
    condition = lookup(var.features, "entra_join", true) || !anytrue([
      lookup(var.features, "intune", true), lookup(var.features, "fslogix", true),
      lookup(var.features, "single_sign_on", true), lookup(var.features, "shared_storage", false),
    ])
    error_message = "With entra_join off, intune, fslogix, single_sign_on and shared_storage must be off too. They need a joined host."
  }
  validation {
    condition     = lookup(var.features, "entra_join", true) || var.environment != "prod"
    error_message = "entra_join must be on in production. Users cannot connect to a host that is not joined."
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

variable "users_object_ids" {
  description = "Object IDs of single Entra users who get a desktop, in addition to the group. Meant for a lab without a group."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.users_object_ids : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", id))])
    error_message = "users_object_ids must be object IDs of users, in lower case."
  }
  validation {
    condition     = !contains(var.users_object_ids, var.users_group_object_id)
    error_message = "users_object_ids must not contain the group in users_group_object_id."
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

    # Extra drives on every host. They are deleted with the host, so at the latest with the next patch.
    data_disks = optional(list(object({
      drive_letter = string
      size_gb      = number
      type         = optional(string, "Premium_LRS")
      caching      = optional(string, "ReadOnly")
      label        = optional(string, "Data")
    })), [])
  })
  default = {}

  validation {
    condition     = var.hosts.disconnected_timeout >= 1
    error_message = "hosts.disconnected_timeout must be at least 1 hour."
  }

  validation {
    condition = alltrue([
      for d in var.hosts.data_disks : can(regex("^[F-Z]$", d.drive_letter)) && can(regex("^[A-Za-z0-9 _-]{1,32}$", d.label)) && d.size_gb >= 4 && d.size_gb <= 32767
    ]) && length(distinct(var.hosts.data_disks[*].drive_letter)) == length(var.hosts.data_disks)
    error_message = "Every disk in hosts.data_disks needs its own drive_letter from F to Z, a size_gb from 4 to 32767, and a label of letters, digits, spaces, - or _."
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
    share_name           = optional(string, "profiles")
  })
  default = {}
}

variable "shared_storage" {
  description = "File shares for data that must outlast the hosts. Used when the shared_storage feature is on. The key is the name of the share."
  type = object({
    storage_account_name = optional(string, "")
    soft_delete_days     = optional(number, 14)
    shares = optional(map(object({
      drive_letter = string
      quota_gb     = optional(number, 100)
    })), { shared = { drive_letter = "S" } })
  })
  default = {}

  validation {
    condition = alltrue([
      for name, s in var.shared_storage.shares : can(regex("^[a-z0-9]([a-z0-9]|-[a-z0-9]){2,62}$", name)) && can(regex("^[F-Z]$", s.drive_letter)) && s.quota_gb >= 100
    ])
    error_message = "A share needs a name of 3 to 63 lowercase letters, digits and hyphens, a drive_letter from F to Z, and a quota_gb of at least 100."
  }

  validation {
    condition = length(distinct(concat([for s in values(var.shared_storage.shares) : s.drive_letter], var.hosts.data_disks[*].drive_letter))) == (
      length(var.shared_storage.shares) + length(var.hosts.data_disks)
    )
    error_message = "Every share and every data disk needs its own drive letter."
  }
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

# --- Existing resources ------------------------------------------------------------------------

variable "existing" {
  description = "Resources that are already there. With use = true the code uses the resource and never changes or deletes it. Otherwise it creates its own."
  type = object({
    # By name, in the environment's own subscription.
    platform_resource_group = optional(object({ use = optional(bool, false), name = optional(string, "") }), {})
    avd_resource_group      = optional(object({ use = optional(bool, false), name = optional(string, "") }), {})
    hosts_resource_group    = optional(object({ use = optional(bool, false), name = optional(string, "") }), {})

    virtual_network         = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    hosts_subnet            = optional(object({ use = optional(bool, false), name = optional(string, "") }), {})
    private_endpoint_subnet = optional(object({ use = optional(bool, false), name = optional(string, "") }), {})
    network_security_group  = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    nat_gateway             = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    route_table             = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    private_dns_zone        = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})

    log_analytics_workspace = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    key_vault               = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    profile_storage         = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    shared_storage          = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
    avd_workspace           = optional(object({ use = optional(bool, false), id = optional(string, "") }), {})
  })
  default = {}

  validation {
    condition = alltrue([
      for item in ["platform_resource_group", "avd_resource_group", "hosts_resource_group", "hosts_subnet", "private_endpoint_subnet"] :
      !var.existing[item].use || var.existing[item].name != ""
    ])
    error_message = "An existing resource group or subnet with use = true needs a name."
  }

  validation {
    condition = alltrue([
      for item, type in {
        virtual_network         = "Microsoft.Network/virtualNetworks"
        network_security_group  = "Microsoft.Network/networkSecurityGroups"
        nat_gateway             = "Microsoft.Network/natGateways"
        route_table             = "Microsoft.Network/routeTables"
        private_dns_zone        = "Microsoft.Network/privateDnsZones"
        log_analytics_workspace = "Microsoft.OperationalInsights/workspaces"
        key_vault               = "Microsoft.KeyVault/vaults"
        profile_storage         = "Microsoft.Storage/storageAccounts"
        shared_storage          = "Microsoft.Storage/storageAccounts"
        avd_workspace           = "Microsoft.DesktopVirtualization/workspaces"
      } : !var.existing[item].use || can(regex("^/subscriptions/[0-9a-fA-F-]{36}/resourceGroups/[^/]+/providers/${type}/[^/]+$", var.existing[item].id))
    ])
    error_message = "An existing resource with use = true needs its full resource ID, of the right type and with the same upper and lower case as in the portal. Open the resource there and choose JSON View."
  }

  validation {
    condition     = var.existing.virtual_network.use || !(var.existing.hosts_subnet.use || var.existing.private_endpoint_subnet.use)
    error_message = "An existing subnet is looked up in existing.virtual_network, so that one must be in use too."
  }

  validation {
    condition     = !var.existing.hosts_subnet.use || !(var.existing.network_security_group.use || var.existing.nat_gateway.use || var.existing.route_table.use)
    error_message = "An existing hosts subnet keeps its own security group, NAT gateway and route table. Set use = false for those three."
  }
}

# --- Role assignments --------------------------------------------------------------------------

variable "role_assignments" {
  description = "Which roles the code assigns, and to which Entra groups. With create = false it leaves the role to you. The roles for users go to users_group_object_id unless group_ids is filled in."
  type = object({
    # What the pipeline and AVD itself need. Assigned by the setup script.
    pipeline_identities = optional(object({ create = optional(bool, true) }), {})

    desktop_users        = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    vm_user_login        = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    profile_users        = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    shared_storage_users = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})

    vm_admin_login        = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    profile_admins        = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    shared_storage_admins = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    session_operators     = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
    password_readers      = optional(object({ create = optional(bool, true), group_ids = optional(list(string), []) }), {})
  })
  default = {}

  validation {
    condition = alltrue(flatten([
      for name, role in var.role_assignments : [
        for id in try(role.group_ids, []) : can(regex("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", lower(id)))
      ]
    ]))
    error_message = "group_ids must hold object IDs of Entra groups."
  }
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
    scripts = optional(list(object({
      name            = string
      file            = string
      run_on          = optional(string, "host")
      timeout_minutes = optional(number, 5)
      settings        = optional(map(string), {})
    })), [])
  })
  default = {}

  validation {
    condition     = alltrue([for s in var.validation.scripts : contains(["host", "runner"], s.run_on)])
    error_message = "run_on of a validation script must be \"host\" or \"runner\"."
  }

  validation {
    condition     = alltrue([for s in var.validation.scripts : can(regex("^([A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\\.(ps1|sh)$", s.file))])
    error_message = "file of a validation script must be the path of a .ps1 or .sh file inside the validation folder, such as \"Test-FileServer.ps1\"."
  }

  validation {
    condition     = alltrue([for s in var.validation.scripts : s.run_on == "runner" || endswith(s.file, ".ps1")])
    error_message = "Hosts run Windows, which has no sh. Use a .ps1 file, or set run_on to \"runner\"."
  }

  validation {
    condition     = length(distinct([for s in var.validation.scripts : s.name])) == length(var.validation.scripts)
    error_message = "Every validation script needs its own name."
  }

  validation {
    condition     = alltrue([for s in var.validation.scripts : s.timeout_minutes > 0 && s.timeout_minutes <= 30])
    error_message = "timeout_minutes of a validation script must be more than 0, and 30 at most."
  }

  validation {
    condition     = alltrue(flatten([for s in var.validation.scripts : [for key in keys(s.settings) : can(regex("^[A-Za-z][A-Za-z0-9_]*$", key))]]))
    error_message = "The settings of a validation script become environment variables, so their names may hold only letters, digits and underscores."
  }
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
