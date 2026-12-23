<#
.SYNOPSIS
Puts a new image version on the idle generation of each environment. The change starts a rollout once it is merged.

.DESCRIPTION
Environments with a marketplace image get the newest marketplace version, unless you name one.
Environments with a gallery image get the version you name. A gallery image never skips an environment:
if nonprod cannot take it now, prod is left alone too.

.PARAMETER Environments
"all" for every environment that is on, or a list of names.
#>
param(
    [string[]] $Environments = @('all'),
    [string] $GalleryVersion = '',
    [string] $MarketplaceVersion = 'latest',
    [int] $Count = 0,
    [string] $BodyFile = ''
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force

$enabled = @(Get-EnvironmentNames | Where-Object { $_ -ne 'images' } | ForEach-Object { Get-AvdSettings $_ } | Where-Object Enabled)
$chosen = @($enabled | Where-Object { $Environments -contains 'all' -or $_.Environment -in $Environments })
if (-not $chosen) { throw 'None of these environments is on. Set "enabled" with the setup script first.' }

function Get-LatestMarketplaceVersion {
    param($Settings)
    $image = $Settings.Image
    $found = Invoke-Az @('vm', 'image', 'list', '--all', '--location', $Settings.Location, '--publisher', $image.publisher,
        '--offer', $image.offer, '--sku', $image.sku, '--output', 'json') | ConvertFrom-Json | Where-Object sku -EQ $image.sku
    $latest = $found.version | Sort-Object { [version]$_ } | Select-Object -Last 1
    if (-not $latest) { throw "No marketplace image found for $($image.offer) $($image.sku)." }
    $latest
}

$lines = @()
$changed = $false
$galleryBlockedBy = ''
foreach ($settings in $enabled) {
    $name = $settings.Environment
    $fromGallery = $settings.Image.source -eq 'gallery'
    $current = Get-RolloutFile $settings.RolloutFile
    $active = $current.active_generation

    if ($settings -notin $chosen) {
        # An environment that is left out must already have the version before a later one may get it.
        if ($fromGallery -and $GalleryVersion -and $current.session_hosts[$active].image_version -ne $GalleryVersion) { $galleryBlockedBy = $name }
        continue
    }
    if ($fromGallery -and -not $GalleryVersion) { $lines += "- **$name**: not changed, because it uses gallery images and no gallery version was given."; continue }
    if ($fromGallery -and $galleryBlockedBy) { $lines += "- **$name**: not changed, because $galleryBlockedBy does not have this image yet."; continue }

    $version = if ($fromGallery) { $GalleryVersion } elseif ($MarketplaceVersion -eq 'latest') { Get-LatestMarketplaceVersion $settings } else { $MarketplaceVersion }
    if ($current.session_hosts[$active].image_version -eq $version) { $lines += "- **$name**: already on $version."; continue }

    try {
        if (-not $current.session_hosts[$active].image_version) {
            # First deployment: there is nothing to replace yet.
            $current.session_hosts[$active].image_version = $version
            if ($Count -gt 0) { $current.session_hosts[$active].count = $Count }
            $next = $current
        }
        else { $next = New-RolloutContent -Current $current -ImageVersion $version -Count $Count }
    }
    catch {
        $lines += "- **$name**: not changed. $($_.Exception.Message)"
        if ($fromGallery) { $galleryBlockedBy = $name }
        continue
    }
    Set-RolloutFile $settings.RolloutFile $next
    $lines += "- **$name**: image $version on $($next.session_hosts[$next.active_generation].count) $($next.active_generation) host(s)."
    $changed = $true
}

Write-Summary ($lines -join "`n")
if ($BodyFile) {
    "Merging this starts the pipeline. In each environment it adds patched hosts, checks them, opens them, and then drains the old ones. Users stay signed in.`n`n$($lines -join "`n")" | Set-Content $BodyFile
}
Set-WorkflowOutput 'changed' $changed.ToString().ToLower()
