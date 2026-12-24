<#
.SYNOPSIS
Passes settings from config/ to a workflow.

.DESCRIPTION
With -List: which environments are on, as a JSON list.
With -Environment: where that environment is and which identity to sign in with. The IDs come from the tfvars file, or from
the GitHub secret AVD_PRIVATE_SETTINGS when the setup script was run with -HideIds.
#>
param([Parameter(Mandatory, ParameterSetName = 'List')] [switch] $List,
    [Parameter(Mandatory, ParameterSetName = 'One')] [string] $Environment,
    [Parameter(ParameterSetName = 'One')] [ValidateSet('deploy', 'plan')] [string] $Identity = 'deploy')

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force

if ($List) {
    $on = @(Get-EnvironmentNames | Where-Object { (Get-AvdSettings $_).Enabled })
    Write-Host "Environments that are on: $(if ($on) { $on -join ', ' } else { 'none' })"
    Set-WorkflowOutput 'enabled' (ConvertTo-Json -InputObject $on -Compress)
    Set-WorkflowOutput 'first' "$($on | Where-Object { $_ -ne 'images' } | Select-Object -First 1)"
    return
}

if ($Environment -notin (Get-EnvironmentNames)) { throw "There is no environment called '$Environment'." }
if ($env:CONFIG_PRIVATE_SETTINGS) { Import-PrivateSettings $Environment $env:CONFIG_PRIVATE_SETTINGS }
$settings = Get-AvdSettings $Environment
if (-not $settings.Enabled) { throw "$Environment is off. Run bootstrap/Initialize-Environment.ps1 for it first." }
$values = [ordered]@{
    client_id       = $settings.Azure["${Identity}_client_id"]
    tenant_id       = $settings.Azure.tenant_id
    subscription_id = $settings.Azure.subscription_id
}
foreach ($name in $values.Keys) {
    if ($values[$name] -notmatch '^[0-9a-fA-F-]{36}$') { throw "azure.$name in config/$Environment.tfvars is not filled in, and there is no GitHub secret AVD_PRIVATE_SETTINGS with it." }
    Set-WorkflowOutput $name $values[$name]
    # The scripts read AZURE_..., Terraform reads ARM_...
    if ($env:GITHUB_ENV) { "AZURE_$($name.ToUpper())=$($values[$name])", "ARM_$($name.ToUpper())=$($values[$name])" | Add-Content $env:GITHUB_ENV }
}
if ($env:GITHUB_ENV) { 'ARM_USE_OIDC=true' | Add-Content $env:GITHUB_ENV }
