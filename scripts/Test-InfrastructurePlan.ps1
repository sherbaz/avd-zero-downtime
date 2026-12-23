# Stops the infrastructure workflow when a plan would delete something users depend on.
param([Parameter(Mandatory)] [string] $PlanJson, [switch] $AllowDestroy)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$plan = Get-Content $PlanJson -Raw | ConvertFrom-Json -Depth 100
$unsafe = @(Get-UnsafeChanges -Plan $plan -AllowDestroy:$AllowDestroy)
if ($unsafe) { throw "This plan is not safe to apply:`n$($unsafe -join "`n")" }
Write-Host 'The plan deletes nothing that users depend on.'
