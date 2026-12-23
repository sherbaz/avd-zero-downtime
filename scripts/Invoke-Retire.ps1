<#
.SYNOPSIS
Looks after draining hosts: warns remaining users, stops empty hosts and proposes their removal.

.DESCRIPTION
Runs on a schedule. It never signs anyone out. When every old host has been stopped for longer than the
rollback window, it sets the old generation's count to zero in session-hosts.json, and the workflow
opens a pull request with that change.
#>
param([Parameter(Mandatory)] [string] $Environment)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force

$settings = Get-AvdSettings $Environment
$rollout = Get-RolloutFile $settings.RolloutFile
$active = $rollout.active_generation
$now = (Get-Date).ToUniversalTime()
$overdue = @()

$old = @(Get-SessionHosts $settings | Where-Object { $_.Generation -ne $active })
Write-Summary "### Old hosts in $Environment"
if (-not $old) { Write-Summary 'There are none.' }

foreach ($item in $old | Sort-Object Name) {
    $action = Get-RetireAction -SessionHost $item -Rollout $settings.Rollout -Now $now
    switch ($action) {
        'close' { Close-SessionHost $settings $item 'draining' }
        'stop' {
            # Count the sessions themselves as well, in case the host's own counter is behind.
            if (@(Get-UserSessions $settings $item).Count -gt 0) { $action = 'wait'; break }
            $null = Invoke-Az @('vm', 'deallocate', '--ids', $item.VmId)
            Set-VmTags -VmId $item.VmId -Set @{ 'avd-autoscale-exclude' = 'retired'; 'avd-emptied-at' = (ConvertTo-TagTime $now) }
        }
        { $_ -in 'warn', 'needs-approval' } {
            $warnedAt = ConvertTo-Utc $item.Tags['avd-warned-at']
            if ($warnedAt -and ($now - $warnedAt).TotalHours -lt $settings.Rollout.warn_every_hours) { break }
            foreach ($session in Get-UserSessions $settings $item | Where-Object State -EQ 'Active') {
                Send-SessionMessage $session 'An updated desktop is ready' 'Please save your work, sign out and sign in again when it suits you. You will get an updated desktop.'
            }
            Set-VmTags -VmId $item.VmId -Set @{ 'avd-warned-at' = (ConvertTo-TagTime $now) }
        }
    }
    if ($action -eq 'needs-approval') { $overdue += $item }
    Write-Summary "- $($item.Name): $($item.Sessions) session(s), $action"
}

if ($overdue) {
    Write-Summary ''
    Write-Summary "**$($overdue.Name -join ', ') still has users after $($settings.Rollout.active_session_limit_hours) hours and is not patched.** Run the *Sign out remaining users* workflow if you want to end those sessions."
    if ($env:GITHUB_ACTIONS) { Write-Host "::warning::Old hosts still have users: $($overdue.Name -join ', ')" }
}

$old = @(Get-SessionHosts $settings | Where-Object { $_.Generation -ne $active })
$remove = Test-GenerationRemovable -SessionHosts $old -WindowHours $settings.Rollout.rollback_window_hours -Now $now
if ($remove) {
    $idle = if ($active -eq 'blue') { 'green' } else { 'blue' }
    $rollout.session_hosts[$idle].count = 0
    Set-RolloutFile $settings.RolloutFile $rollout
    Write-Summary ''
    Write-Summary "The rollback window has passed. Proposing to delete the $idle hosts."
}
if ($env:GITHUB_OUTPUT) { "remove=$($remove.ToString().ToLower())" | Add-Content $env:GITHUB_OUTPUT }
