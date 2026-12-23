<#
.SYNOPSIS
Points an environment back at its previous generation, while those hosts still exist.
#>
param([Parameter(Mandatory)] [string] $Environment)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment
$content = Get-RolloutFile $settings.RolloutFile
$previous = if ($content.active_generation -eq 'blue') { 'green' } else { 'blue' }
if ([int]$content.session_hosts[$previous].count -eq 0) {
    throw "The previous hosts are gone. Roll out the earlier image version with the 'Propose rollout' workflow instead."
}
$content.active_generation = $previous
Set-RolloutFile $settings.RolloutFile $content
Write-Host "$Environment will go back to '$previous' (image $($content.session_hosts[$previous].image_version))."
if ($env:GITHUB_OUTPUT) { "generation=$previous" | Add-Content $env:GITHUB_OUTPUT }
