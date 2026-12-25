<#
.SYNOPSIS
Deletes an environment that has allow_destroy = true in its tfvars file.
#>
param(
    [Parameter(Mandatory)] [string] $Environment,
    [int] $RetrySeconds = 60
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment
if (-not $settings.AllowDestroy) { throw "allow_destroy is not true in config/$Environment.tfvars." }

$stacks = @(Get-EnvironmentStacks $Environment)
[array]::Reverse($stacks)
foreach ($stack in $stacks) { Initialize-Stack $settings $stack }

# Host records go first, so the host pool can be deleted.
if ((Invoke-Az @('group', 'exists', '--name', $settings.HostsGroup)).Trim() -eq 'true') {
    $hosts = @(Get-SessionHosts $settings)
    foreach ($item in $hosts) { Remove-HostRecords $settings $item }
    Start-DeletedHosts $hosts
}
foreach ($stack in $stacks) {
    $arguments = @('destroy', '-input=false', '-auto-approve', '-lock-timeout=5m') + @(Get-VarFileArguments $Environment)
    try { Invoke-Terraform $stack $arguments }
    catch {
        # Azure can say for a moment that a host pool still has application groups, although they are gone.
        Write-Host "$_ Trying once more in $RetrySeconds seconds."
        Start-Sleep -Seconds $RetrySeconds
        Invoke-Terraform $stack $arguments
    }
}
