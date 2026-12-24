# One session host. Hosts are never changed in place: a new image or size means a new host.
#
# This is local code on purpose. The Azure Verified Module for virtual machines always resets a VM's tags to the
# values in the code. Here the rollout changes the tags of a running host to open, drain and retire it, so a later
# "terraform apply" would undo that and close hosts that have users on them.

# Each host has its own local administrator password, for emergencies.
resource "random_password" "admin" {
  length           = 24
  min_lower        = 2
  min_upper        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!#%*-_=+"
}

# Stored before the host is made. Written through Azure Resource Manager, so the pipeline needs no access to the
# secrets in the vault. An action, not a resource, because Resource Manager can write secrets but not delete them.
resource "azapi_resource_action" "store_password" {
  type        = "Microsoft.KeyVault/vaults/secrets@2023-07-01"
  resource_id = "${var.key_vault_id}/secrets/${var.name}-admin-password"
  method      = "PUT"

  body = {
    properties = {
      contentType = "Password of ${var.size.admin_username} on ${var.name}"
      attributes  = { enabled = true }
    }
  }
  sensitive_body = {
    properties = {
      value = random_password.admin.result
    }
  }
}

# Overwrites and disables the secret when the host is deleted.
resource "azapi_resource_action" "retire_password" {
  type        = "Microsoft.KeyVault/vaults/secrets@2023-07-01"
  resource_id = "${var.key_vault_id}/secrets/${var.name}-admin-password"
  method      = "PUT"
  when        = "destroy"

  body = {
    properties = {
      contentType = "${var.name} was deleted"
      attributes  = { enabled = false }
      value       = "deleted"
    }
  }
}

resource "azurerm_network_interface" "host" {
  name                = "nic-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
  }

  lifecycle {
    # A host keeps the subnet it was made in. Another subnet applies to the next hosts.
    ignore_changes = all
  }
}

resource "azurerm_windows_virtual_machine" "host" {
  name                       = var.name
  computer_name              = var.name
  resource_group_name        = var.resource_group_name
  location                   = var.location
  zone                       = var.zone
  size                       = var.size.vm_size
  network_interface_ids      = [azurerm_network_interface.host.id]
  admin_username             = var.size.admin_username
  admin_password             = random_password.admin.result
  license_type               = "Windows_Client"
  secure_boot_enabled        = var.size.trusted_launch
  vtpm_enabled               = var.size.trusted_launch
  encryption_at_host_enabled = var.size.encryption_at_host
  timezone                   = var.size.time_zone

  # Patches arrive in the image. A host that patched itself could restart under its users.
  automatic_updates_enabled = false
  patch_mode                = "Manual"

  source_image_id = var.image.gallery_image_id == null ? null : "${var.image.gallery_image_id}/versions/${var.image.version}"

  dynamic "source_image_reference" {
    for_each = var.image.marketplace_image == null ? [] : [var.image.marketplace_image]

    content {
      publisher = source_image_reference.value.publisher
      offer     = source_image_reference.value.offer
      sku       = source_image_reference.value.sku
      version   = var.image.version
    }
  }

  os_disk {
    name                 = "osdisk-${var.name}"
    caching              = "ReadWrite"
    storage_account_type = var.size.os_disk_type
    disk_size_gb         = var.size.os_disk_size_gb
  }

  identity {
    type = "SystemAssigned"
  }

  boot_diagnostics {}

  # A new host starts excluded from autoscale. The rollout workflow removes the tag when it opens the host.
  tags = merge(var.tags, {
    (var.exclusion_tag) = "validating"
    avd-generation      = var.generation
    avd-image-version   = var.image.version
    avd-host-pool       = var.host_pool
  })

  lifecycle {
    # Another size, disk or zone applies to the next hosts. The rollout and retire workflows own the tags.
    ignore_changes = all
  }

  depends_on = [azapi_resource_action.store_password]
}

# Data disks, in one step and only once, right after the host is made. They are deleted with the host.
resource "azapi_resource_action" "data_disks" {
  type        = "Microsoft.Compute/virtualMachines@2024-07-01"
  resource_id = azurerm_windows_virtual_machine.host.id
  method      = "PATCH"

  body = {
    properties = {
      storageProfile = {
        dataDisks = [
          for i, disk in var.size.data_disks : {
            lun          = i
            name         = "datadisk-${var.name}-${disk.drive_letter}"
            createOption = "Empty"
            deleteOption = "Delete"
            diskSizeGB   = disk.size_gb
            caching      = disk.caching
            managedDisk  = { storageAccountType = disk.type }
          }
        ]
      }
    }
  }

  lifecycle {
    # Disks are never added to or removed from a host that is already there.
    ignore_changes       = [body]
    replace_triggered_by = [azurerm_windows_virtual_machine.host]
  }
}

module "login" {
  source   = "../role-assignment"
  for_each = var.logins

  scope     = azurerm_windows_virtual_machine.host.id
  role      = each.key
  group_ids = each.value.group_ids
  user_ids  = each.value.user_ids
}

# Joins Entra ID, and enrols in Intune when that feature is on.
resource "azurerm_virtual_machine_extension" "entra_join" {
  count = var.entra_join ? 1 : 0

  name                       = "AADLoginForWindows"
  virtual_machine_id         = azurerm_windows_virtual_machine.host.id
  publisher                  = "Microsoft.Azure.ActiveDirectory"
  type                       = "AADLoginForWindows"
  type_handler_version       = "2.2"
  auto_upgrade_minor_version = true

  settings = var.intune ? jsonencode({
    mdmId = "0000000a-0000-0000-c000-000000000000"
  }) : null

  lifecycle {
    ignore_changes = [settings]
  }
}

resource "azurerm_virtual_machine_extension" "monitor_agent" {
  count = var.monitoring ? 1 : 0

  name                       = "AzureMonitorWindowsAgent"
  virtual_machine_id         = azurerm_windows_virtual_machine.host.id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorWindowsAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true

  depends_on = [azurerm_virtual_machine_extension.entra_join]
}

resource "azurerm_monitor_data_collection_rule_association" "host" {
  count = var.monitoring ? 1 : 0

  name                    = "avd-insights"
  target_resource_id      = azurerm_windows_virtual_machine.host.id
  data_collection_rule_id = var.data_collection_rule_id

  depends_on = [azurerm_virtual_machine_extension.monitor_agent]
}

# Configures the host and registers it with the pool, with its remote desktop listener off.
# The rollout workflow turns the listener on only after it has closed the host to users.
resource "azurerm_virtual_machine_run_command" "register" {
  name               = "register-session-host"
  location           = var.location
  virtual_machine_id = azurerm_windows_virtual_machine.host.id
  tags               = var.tags

  source {
    script = file("${path.module}/../../../scripts/guest/Register-SessionHost.ps1")
  }

  parameter {
    name  = "ProfileSharePath"
    value = var.profile_share_path == "" ? "none" : var.profile_share_path
  }

  parameter {
    name  = "ProfileSizeMB"
    value = tostring(var.profile_size_mb)
  }

  # Drive letter, size in GB and label, such as "F=128=Data;G=64=Apps".
  parameter {
    name  = "DataDisks"
    value = length(var.size.data_disks) == 0 ? "none" : join(";", [for disk in var.size.data_disks : "${disk.drive_letter}=${disk.size_gb}=${disk.label}"])
  }

  # Drive letter and share, such as "S=\\\\account.file.core.windows.net\\shared".
  parameter {
    name  = "SharedDrives"
    value = length(var.shared_drives) == 0 ? "none" : join(";", [for letter, path in var.shared_drives : "${letter}=${path}"])
  }

  parameter {
    name  = "DisconnectedTimeoutHours"
    value = tostring(var.size.disconnected_timeout)
  }

  protected_parameter {
    name  = "RegistrationToken"
    value = var.registration_token == "" ? "none" : var.registration_token
  }

  depends_on = [
    azurerm_virtual_machine_extension.entra_join,
    azurerm_virtual_machine_extension.monitor_agent,
    azapi_resource_action.data_disks,
  ]

  lifecycle {
    # Runs once per host. A later token or script change must not touch a host with users on it.
    ignore_changes = [source, parameter, protected_parameter, tags]
  }
}
