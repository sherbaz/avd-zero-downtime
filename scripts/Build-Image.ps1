<#
.SYNOPSIS
Builds a patched image with Packer, tags it with its Windows build and proposes it for the first environment.
#>
param([Parameter(Mandatory)] [string] $FirstEnvironment)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$root = Split-Path $PSScriptRoot -Parent
$settings = Get-AvdSettings 'images'
$image = $settings.Image
$run = if ($env:GITHUB_RUN_NUMBER) { $env:GITHUB_RUN_NUMBER } else { (Get-Date).ToString('ddHHmm').TrimStart('0') }
$version = "$((Get-Date).ToUniversalTime().ToString('yyyy.M')).$run"
$ip = (Invoke-RestMethod 'https://api.ipify.org').Trim()
$template = Join-Path $root 'image'

& packer init $template
if ($LASTEXITCODE) { throw 'packer init failed.' }
& packer build -color=false `
    -var "subscription_id=$(Get-SubscriptionId)" -var "location=$($settings.Location)" `
    -var "gallery_resource_group=$($image.gallery_resource_group)" -var "gallery_name=$($image.gallery_name)" `
    -var "image_definition=$($image.definition)" -var "image_version=$version" `
    -var "source_publisher=$($image.publisher)" -var "source_offer=$($image.offer)" -var "source_sku=$($image.sku)" `
    -var "vm_size=$($image.build_vm_size)" -var "replication_storage_type=$($image.replication_storage_type)" `
    -var "runner_ip=$ip" $template
if ($LASTEXITCODE) { throw 'packer build failed. No image was published.' }

# Hosts are checked against this build before they open.
Update-AzLogin -Force
$build = (Get-Content (Join-Path $template 'os-build.txt') -Raw).Trim()
$null = Invoke-Az @('sig', 'image-version', 'update', '--resource-group', $image.gallery_resource_group, '--gallery-name', $image.gallery_name,
    '--gallery-image-definition', $image.definition, '--gallery-image-version', $version, '--set', "tags.os_build=$build", '--output', 'none')
Write-Summary "Published image $version on Windows build $build."

& (Join-Path $PSScriptRoot 'Set-ImageVersion.ps1') -Environment $FirstEnvironment -ImageVersion $version
$body = New-TemporaryFile
"Image $version is patched to Windows build $build.`n`nMerging this adds patched hosts to $FirstEnvironment beside the current ones." | Set-Content $body
& (Join-Path $PSScriptRoot 'new-change-request.sh') $FirstEnvironment "avd/rollout-$FirstEnvironment" "Patch $FirstEnvironment with image $version" "$body"
if ($LASTEXITCODE) { throw 'Opening the pull request failed.' }
