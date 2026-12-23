<#
.SYNOPSIS
Puts a new image version on the idle generation in session-hosts.json. The change starts a rollout once it is merged.

.PARAMETER ImageVersion
A gallery version, a marketplace version, or "latest" to look up the newest marketplace version.
#>
param([Parameter(Mandatory)] [string] $Environment, [string] $ImageVersion = 'latest', [int] $Count = 0)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment

if ($ImageVersion -eq 'latest') {
    if ($settings.Image.source -ne 'marketplace') { throw '"latest" works only for environments that use a marketplace image.' }
    $image = $settings.Image
    $versions = Invoke-Az @('vm', 'image', 'list', '--all', '--location', $settings.Location, '--publisher', $image.publisher,
        '--offer', $image.offer, '--sku', $image.sku, '--output', 'json') | ConvertFrom-Json | Where-Object sku -EQ $image.sku
    $ImageVersion = $versions.version | Sort-Object { [version]$_ } | Select-Object -Last 1
    if (-not $ImageVersion) { throw "No marketplace image found for $($image.offer) $($image.sku)." }
}

$current = Get-RolloutFile $settings.RolloutFile
$active = $current.active_generation
$changed = $current.session_hosts[$active].image_version -ne $ImageVersion
if ($changed) {
    if ($current.session_hosts[$active].image_version -in '', 'CHANGE-ME') {
        # First deployment: there is nothing to replace yet.
        $current.session_hosts[$active].image_version = $ImageVersion
        if ($Count -gt 0) { $current.session_hosts[$active].count = $Count }
        $next = $current
    }
    else { $next = New-RolloutContent -Current $current -ImageVersion $ImageVersion -Count $Count }
    Set-RolloutFile $settings.RolloutFile $next
    Write-Host "$Environment will move to image $ImageVersion on '$($next.active_generation)'."
}
else { Write-Host "$Environment already uses image $ImageVersion." }

if ($env:GITHUB_OUTPUT) {
    "changed=$($changed.ToString().ToLower())" | Add-Content $env:GITHUB_OUTPUT
    "version=$ImageVersion" | Add-Content $env:GITHUB_OUTPUT
}
