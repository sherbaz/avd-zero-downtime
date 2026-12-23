<#
.SYNOPSIS
Plans everything in one environment, and says whether there is anything to do.

.DESCRIPTION
Changes nothing in Azure. The plan is written to the run's summary. A later step compares its fingerprint with
the plan at the moment of applying, so that what was approved is what happens.

.PARAMETER Preview
For pull requests, where the pipeline may only read: does not refresh from Azure and does not lock the state.

.PARAMETER NoLock
For the drift check, so that it never stands in the way of a rollout.
#>
param([Parameter(Mandatory)] [string] $Environment, [switch] $Preview, [switch] $NoLock)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment
$extra = if ($Preview) { '-refresh=false', '-lock=false' } elseif ($NoLock) { , '-lock=false' } else { , '-lock-timeout=5m' }
$work = $false
$file = Join-Path ([IO.Path]::GetTempPath()) "avd-$Environment-plan.tfplan"

Write-Summary "## Plan for $Environment"
foreach ($stack in Get-EnvironmentStacks $Environment) {
    $output = "$($stack -replace '-', '_')_digest"
    Initialize-Stack $settings $stack
    if ($stack -eq 'session-hosts') {
        $rollout = Get-RolloutFile $settings.RolloutFile
        $wanted = $rollout.session_hosts[$rollout.active_generation]
        if (-not $wanted.image_version) {
            Write-Summary "`n**$stack**: no image version yet. Run *Propose rollout* once the infrastructure exists."
            Set-WorkflowOutput $output 'unknown'
            continue
        }
        if (-not $infrastructureExists) {
            Write-Summary "`n**$stack**: $($wanted.count) host(s) on image $($wanted.image_version), once the infrastructure exists."
            Set-WorkflowOutput $output 'unknown'
            $work = $true
            continue
        }
    }
    if ($stack -eq 'infrastructure') {
        $outputs = & terraform "-chdir=$(Join-Path (Split-Path $PSScriptRoot -Parent) "terraform/$stack")" output -json
        if ($LASTEXITCODE -ne 0) { throw "Reading the state of $stack failed." }
        $infrastructureExists = [bool]($outputs | ConvertFrom-Json -AsHashtable)['key_vault_id']
    }

    try { $plan = New-Plan $settings $stack $file $extra }
    finally { Remove-Item $file -Force -ErrorAction SilentlyContinue }
    $changes = @(Get-PlanChanges $plan)
    Write-Summary "`n**$stack**: $($changes.Count) change(s)"
    if ($changes) {
        Write-Summary "`n``````text`n$($changes -join "`n")`n``````"
        $work = $true
    }
    if ($stack -ne 'session-hosts') {
        $unsafe = @(Get-UnsafeChanges -Plan $plan -AllowDestroy:$settings.AllowDestroy)
        if ($unsafe) { throw "This plan is not safe to apply:`n$($unsafe -join "`n")" }
    }
    elseif (-not $Preview -and -not (Test-RolloutComplete $rollout @(Get-SessionHosts $settings))) {
        Write-Summary "`nThe rollout to **$($rollout.active_generation)** on image $($wanted.image_version) is not finished, so the hosts will be checked, opened and drained."
        $work = $true
    }
    Set-WorkflowOutput $output (Get-ChangesDigest $changes)
}
Set-WorkflowOutput 'changes' $work.ToString().ToLower()
