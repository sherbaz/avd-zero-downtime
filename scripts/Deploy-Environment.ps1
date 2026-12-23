<#
.SYNOPSIS
Applies everything in one environment: first the infrastructure, then the session hosts.

.DESCRIPTION
Plans again and stops if the result differs from the plan made earlier in the run, which is the one that was approved.
#>
param([Parameter(Mandatory)] [string] $Environment, [string] $ApprovedInfrastructure = '', [string] $ApprovedHosts = '')

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment
$file = Join-Path ([IO.Path]::GetTempPath()) "avd-$Environment-infrastructure.tfplan"

foreach ($stack in Get-EnvironmentStacks $Environment) {
    Initialize-Stack $settings $stack
    if ($stack -eq 'session-hosts') {
        & (Join-Path $PSScriptRoot 'Deploy-SessionHosts.ps1') -Environment $Environment -Approved $ApprovedHosts
        continue
    }
    try {
        $plan = New-Plan $settings $stack $file @('-lock-timeout=5m')
        Assert-ApprovedChanges @(Get-PlanChanges $plan) $ApprovedInfrastructure
        $unsafe = @(Get-UnsafeChanges -Plan $plan -AllowDestroy:$settings.AllowDestroy)
        if ($unsafe) { throw "This plan is not safe to apply:`n$($unsafe -join "`n")" }
        Invoke-Terraform $stack @('apply', '-input=false', '-lock-timeout=5m', $file)
    }
    finally { Remove-Item $file -Force -ErrorAction SilentlyContinue }
}
