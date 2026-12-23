packer {
  required_version = "~> 1.16"

  required_plugins {
    azure = {
      source  = "github.com/hashicorp/azure"
      version = "~> 2.6"
    }
    windows-update = {
      source  = "github.com/rgl/windows-update"
      version = "~> 0.18"
    }
  }
}

variable "subscription_id" { type = string }
variable "location" { type = string }
variable "gallery_resource_group" { type = string }
variable "gallery_name" { type = string }
variable "image_definition" { type = string }
variable "image_version" { type = string }
variable "source_publisher" { type = string }
variable "source_offer" { type = string }
variable "source_sku" { type = string }
variable "vm_size" { type = string }
variable "replication_storage_type" { type = string }

variable "runner_ip" {
  description = "Only this address may reach the temporary build VM."
  type        = string
}

source "azure-arm" "avd" {
  use_azure_cli_auth = true
  subscription_id    = var.subscription_id
  location           = var.location
  vm_size            = var.vm_size

  os_type             = "Windows"
  image_publisher     = var.source_publisher
  image_offer         = var.source_offer
  image_sku           = var.source_sku
  image_version       = "latest"
  license_type        = "Windows_Client"
  security_type       = "TrustedLaunch"
  secure_boot_enabled = true
  vtpm_enabled        = true

  communicator                 = "winrm"
  winrm_use_ssl                = true
  winrm_insecure               = true
  winrm_timeout                = "15m"
  winrm_username               = "packer"
  allowed_inbound_ip_addresses = [var.runner_ip]

  shared_image_gallery_destination {
    subscription         = var.subscription_id
    resource_group       = var.gallery_resource_group
    gallery_name         = var.gallery_name
    image_name           = var.image_definition
    image_version        = var.image_version
    storage_account_type = var.replication_storage_type

    target_region {
      name     = var.location
      replicas = 2
    }
  }

  azure_tags = {
    workload   = "avd"
    managed-by = "packer"
  }
}

build {
  sources = ["source.azure-arm.avd"]

  # Every update except previews and drivers, restarting as often as needed.
  provisioner "windows-update" {
    search_criteria = "IsInstalled=0"
    filters = [
      "exclude:$_.Title -like '*Preview*'",
      "exclude:$_.Type -eq 'Driver'",
      "include:$true",
    ]
    update_limit = 50
  }

  provisioner "powershell" {
    scripts = [
      "${path.root}/scripts/Install-AvdAgentFiles.ps1",
      "${path.root}/scripts/Install-Applications.ps1",
    ]
  }

  provisioner "windows-restart" {
    restart_timeout = "30m"
  }

  # Fails the build when a security update is missing or a restart is pending.
  provisioner "powershell" {
    script = "${path.root}/scripts/Test-Image.ps1"
  }

  provisioner "file" {
    direction   = "download"
    source      = "C:\\AVD\\os-build.txt"
    destination = "${path.root}/os-build.txt"
  }

  # Must be last: generalises the image.
  provisioner "powershell" {
    script = "${path.root}/scripts/Invoke-Sysprep.ps1"
  }
}
