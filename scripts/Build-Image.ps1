<#
.SYNOPSIS
Builds a patched image with Packer, tags it with its Windows build and proposes it for every environment that uses gallery images.
#>
param()

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$root = Split-Path $PSScriptRoot -Parent
$settings = Get-AvdSettings 'images'
$gallery = $settings.Gallery
$image = $settings.ImageBuild
$run = if ($env:GITHUB_RUN_NUMBER) { $env:GITHUB_RUN_NUMBER } else { (Get-Date).ToString('ddHHmm').TrimStart('0') }
$version = "$((Get-Date).ToUniversalTime().ToString('yyyy.M')).$run"
$ip = (Invoke-RestMethod 'https://api.ipify.org').Trim()
$template = Join-Path $root 'image'

& packer init $template
if ($LASTEXITCODE) { throw 'packer init failed.' }
& packer build -color=false `
    -var "subscription_id=$(Get-SubscriptionId)" -var "location=$($settings.Location)" `
    -var "gallery_resource_group=$($gallery.resource_group)" -var "gallery_name=$($gallery.name)" `
    -var "image_definition=$($gallery.definition)" -var "image_version=$version" `
    -var "source_publisher=$($image.publisher)" -var "source_offer=$($image.offer)" -var "source_sku=$($image.sku)" `
    -var "vm_size=$($image.vm_size)" -var "replication_storage_type=$($image.replication_storage_type)" `
    -var "runner_ip=$ip" $template
if ($LASTEXITCODE) { throw 'packer build failed. No image was published.' }

# Hosts are checked against this build before they open.
Update-AzLogin -Force
$build = (Get-Content (Join-Path $template 'os-build.txt') -Raw).Trim()
$null = Invoke-Az @('sig', 'image-version', 'update', '--resource-group', $gallery.resource_group, '--gallery-name', $gallery.name,
    '--gallery-image-definition', $gallery.definition, '--gallery-image-version', $version, '--set', "tags.os_build=$build", '--output', 'none')
Write-Summary "Published image $version on Windows build $build."

Set-WorkflowOutput 'version' $version
