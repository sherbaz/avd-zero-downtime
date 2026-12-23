# One session host. Hosts are never changed in place: a new image or size means a new host.

locals {
  gallery = var.settings.image.source == "gallery"
}

resource "azurerm_network_interface" "host" {
  name                = "nic-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.settings.location
  tags                = var.settings.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_windows_virtual_machine" "host" {
  name                       = var.name
  computer_name              = var.name
  resource_group_name        = var.resource_group_name
  location                   = var.settings.location
  zone                       = var.zone
  size                       = var.settings.hosts.vm_size
  network_interface_ids      = [azurerm_network_interface.host.id]
  admin_username             = var.settings.hosts.admin_username
  admin_password             = var.admin_password
  license_type               = "Windows_Client"
  secure_boot_enabled        = var.settings.hosts.trusted_launch
  vtpm_enabled               = var.settings.hosts.trusted_launch
  encryption_at_host_enabled = var.settings.hosts.encryption_at_host
  timezone                   = var.settings.hosts.time_zone

  # Patches arrive in the image. A host that patched itself could restart under its users.
  automatic_updates_enabled = false
  patch_mode                = "Manual"

  source_image_id = local.gallery ? "${var.image_definition_id}/versions/${var.image_version}" : null

  dynamic "source_image_reference" {
    for_each = local.gallery ? [] : [var.settings.image]

    content {
      publisher = source_image_reference.value.publisher
      offer     = source_image_reference.value.offer
      sku       = source_image_reference.value.sku
      version   = var.image_version
    }
  }

  os_disk {
    name                 = "osdisk-${var.name}"
    caching              = "ReadWrite"
    storage_account_type = var.settings.hosts.os_disk_type
    disk_size_gb         = var.settings.hosts.os_disk_size_gb
  }

  identity {
    type = "SystemAssigned"
  }

  boot_diagnostics {}

  # A new host starts excluded from autoscale. The rollout workflow removes the tag when it opens the host.
  tags = merge(var.settings.tags, {
    (var.settings.names.exclusion_tag)   = "validating"
    (var.settings.names.host_generation) = var.generation
    avd-image-version                    = var.image_version
  })

  lifecycle {
    # The rollout and retire workflows own the tags after creation.
    ignore_changes = [tags]
  }
}

# Joins Entra ID, and enrols in Intune when that feature is on.
resource "azurerm_virtual_machine_extension" "entra_join" {
  name                       = "AADLoginForWindows"
  virtual_machine_id         = azurerm_windows_virtual_machine.host.id
  publisher                  = "Microsoft.Azure.ActiveDirectory"
  type                       = "AADLoginForWindows"
  type_handler_version       = "2.2"
  auto_upgrade_minor_version = true

  settings = var.settings.features.intune ? jsonencode({
    mdmId = "0000000a-0000-0000-c000-000000000000"
  }) : null
}

resource "azurerm_virtual_machine_extension" "monitor_agent" {
  count = var.settings.features.monitoring ? 1 : 0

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
  count = var.settings.features.monitoring ? 1 : 0

  name                    = "avd-insights"
  target_resource_id      = azurerm_windows_virtual_machine.host.id
  data_collection_rule_id = var.data_collection_rule

  depends_on = [azurerm_virtual_machine_extension.monitor_agent]
}

# Configures the host and registers it with the pool, with its remote desktop listener off.
# The rollout workflow turns the listener on only after it has closed the host to users.
resource "azurerm_virtual_machine_run_command" "register" {
  name               = "register-session-host"
  location           = var.settings.location
  virtual_machine_id = azurerm_windows_virtual_machine.host.id
  tags               = var.settings.tags

  source {
    script = file("${path.module}/../../../scripts/guest/Register-SessionHost.ps1")
  }

  parameter {
    name  = "ProfileSharePath"
    value = var.profile_share_path == "" ? "none" : var.profile_share_path
  }

  parameter {
    name  = "ProfileSizeMB"
    value = tostring(var.settings.fslogix.profile_size_mb)
  }

  parameter {
    name  = "DisconnectedTimeoutHours"
    value = tostring(var.settings.hosts.disconnected_timeout)
  }

  protected_parameter {
    name  = "RegistrationToken"
    value = var.registration_token == "" ? "none" : var.registration_token
  }

  depends_on = [
    azurerm_virtual_machine_extension.entra_join,
    azurerm_virtual_machine_extension.monitor_agent,
  ]

  lifecycle {
    # Runs once per host. A later token or script change must not touch a host with users on it.
    ignore_changes = [source, parameter, protected_parameter, tags]
  }
}

output "vm_id" {
  value = azurerm_windows_virtual_machine.host.id
}
