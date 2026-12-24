<#
.SYNOPSIS
Makes the session hosts match config/<environment>.hosts.tfvars.json without interrupting users.

.DESCRIPTION
1. Plans with Terraform and refuses any change that would touch a host with users on it.
2. Applies the plan. New hosts join the pool closed to users.
3. Checks every host of the active generation. A failed host is rebuilt once.
4. Opens one host, watches it, then opens the rest.
5. Drains the hosts of the other generation. Nobody is signed out.

It can be run again at any point: hosts that are already open are left alone, and unopened ones are made again.
#>
param(
    [Parameter(Mandatory)] [string] $Environment,
    # Fingerprint of the approved changes. The rollout stops if the plan is different now.
    [string] $Approved = '',
    [string] $ReportFolder = 'reports',
    [int] $PollSeconds = 60,
    # How long a new host is left alone after a restart, before it gets another one.
    [double] $SettleMinutes = 8
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force

$settings = Get-AvdSettings $Environment
$rollout = Get-RolloutFile $settings.RolloutFile
$active = $rollout.active_generation
$expected = [int]$rollout.session_hosts[$active].count
if (-not $rollout.session_hosts[$active].image_version) {
    Write-Summary "$Environment has no image version yet. Run the *Propose rollout* workflow to set one."
    return
}
# Stops here, before anything changes, if a script is missing.
$null = Get-ValidationScripts $settings
$minimumBuild = Get-MinimumBuild $settings $rollout.session_hosts[$active].image_version

function Update-Hosts {
    # Plan, safety check, clean-up of old records, apply.
    param([string[]] $Replace = @(), [string] $Approved = '', [string[]] $Ignore = @())

    $env:TF_VAR_registration_token = New-RegistrationToken $settings
    $planFile = Join-Path ([IO.Path]::GetTempPath()) "avd-$Environment.tfplan"
    $watcher = $null
    try {
        $plan = New-Plan $settings 'session-hosts' $planFile (@('-lock-timeout=5m') +
            @($Replace | ForEach-Object { "-replace=module.host[`"$_`"].azurerm_windows_virtual_machine.host" }))
        Assert-ApprovedChanges @(Get-PlanChanges $plan) $Approved

        $hosts = @(Get-SessionHosts $settings)
        $unsafe = @(Get-UnsafeChanges -Plan $plan -SessionHosts $hosts)
        if ($unsafe) { throw "Stopped before changing anything, because this would interrupt users:`n$($unsafe -join "`n")" }

        $names = @(Get-DeletedHosts $plan)
        $deleted = @($hosts | Where-Object Name -In $names)
        foreach ($item in $deleted) { Write-Host "Removing the records of $($item.Name)."; Remove-HostRecords $settings $item }
        Start-DeletedHosts $deleted

        $watcher = Start-Process pwsh -ArgumentList '-NoProfile', '-File', (Join-Path $PSScriptRoot 'Keep-NewHostsClosed.ps1'), '-Environment', $Environment -PassThru -NoNewWindow
        Invoke-Terraform 'session-hosts' @('apply', '-input=false', '-lock-timeout=5m', $planFile)
        Wait-ForClosedHosts $Ignore
    }
    finally {
        if ($watcher -and -not $watcher.HasExited) { $watcher.Kill() }
        # The plan holds secrets.
        Remove-Item $planFile -Force -ErrorAction SilentlyContinue
        Remove-Item Env:TF_VAR_registration_token -ErrorAction SilentlyContinue
    }
}

function Get-ActiveHosts { @(Get-SessionHosts $settings | Where-Object Generation -EQ $active) }

function Wait-ForClosedHosts {
    # Every unopened host must be registered and closed before its remote desktop is switched on.
    param([string[]] $Ignore = @())
    $deadline = (Get-Date).AddMinutes(20)
    while ($true) {
        $new = @(Get-ActiveHosts | Where-Object { $_.State -eq 'validating' -and $_.Name -notin $Ignore })
        foreach ($item in $new) {
            if ($item.Sessions -gt 0) { throw "$($item.Name) received a user before it was checked. It stays closed. Investigate before trying again." }
            if ($item.Registered -and $item.AllowNewSession) { Set-AllowNewSession $settings $item.RecordName $false }
        }
        $waiting = @($new | Where-Object { -not $_.Registered -or $_.AllowNewSession })
        if (-not $waiting) { return }
        if ((Get-Date) -gt $deadline) { Write-Warning "Not registered in time: $($waiting.Name -join ', ')."; return }
        Start-Sleep -Seconds ([math]::Min(15, $PollSeconds))
    }
}

function Start-Hosts {
    # Prepares unopened hosts for their checks. Never restarts a host that has sessions.
    param([object[]] $SessionHosts)
    foreach ($item in $SessionHosts) {
        if ($item.State -eq 'validating' -and $item.Registered -and -not $item.AllowNewSession) {
            $result = Invoke-GuestScript $item.VmId 'Enable-RemoteDesktop.ps1'
            if ($result.Output -notmatch 'Remote desktop is on') { Write-Warning "Remote desktop on $($item.Name): $($result.Error)" }
            if ($item.Sessions -eq 0) { $null = Invoke-Az @('vm', 'restart', '--ids', $item.VmId, '--no-wait') }
        }
        elseif ($item.State -ne 'validating' -and $item.Status -ne 'Available') {
            $null = Invoke-Az @('vm', 'start', '--ids', $item.VmId, '--no-wait')
        }
    }
}

function Test-Hosts {
    # Repeats the checks until every host passes or time runs out. Returns the last results per host.
    # Windows sometimes asks for another restart after the first one, for example when it removes a feature. If that
    # comes within a few minutes, while Windows is still finishing its own work, it can go on asking after every start.
    $restarts = @{}
    $restartedAt = @{}
    $startedAt = Get-Date
    $deadline = (Get-Date).AddMinutes([double]$settings.Rollout.validation_timeout_minutes)
    $results = [ordered]@{}
    while ($true) {
        foreach ($item in Get-ActiveHosts | Where-Object State -NE 'open' | Sort-Object Name) {
            if ($results.Contains($item.Name) -and -not ($results[$item.Name] | Where-Object { -not $_.Ok })) { continue }
            $results[$item.Name] = @(Test-SessionHost $settings $item $minimumBuild)
            $failed = @($results[$item.Name] | Where-Object { -not $_.Ok })
            Write-Host "$($item.Name): $(if ($failed) { "waiting for $($failed.Name -join ', ')" } else { 'passed' })"
            if ($failed.Name -contains 'No restart pending' -and -not $item.AllowNewSession -and $item.Sessions -eq 0 -and $restarts[$item.Name] -lt 3 -and
                ((Get-Date) - ($restartedAt[$item.Name] ?? $startedAt)).TotalMinutes -ge $SettleMinutes) {
                $restarts[$item.Name]++
                Write-Host "Restarting $($item.Name), because Windows asks for it."
                $null = Invoke-Az @('vm', 'restart', '--ids', $item.VmId)
                $restartedAt[$item.Name] = Get-Date
            }
        }
        $open = @($results.Keys | Where-Object { $results[$_] | Where-Object { -not $_.Ok } })
        if (-not $open -or (Get-Date) -gt $deadline) { return $results }
        Start-Sleep -Seconds $PollSeconds
    }
}

function Write-Report {
    param($Results, [string] $Title)
    New-Item $ReportFolder -ItemType Directory -Force | Out-Null
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss')
    @{ environment = $Environment; generation = $active; image_version = $rollout.session_hosts[$active].image_version
        minimum_build = $minimumBuild; checked_at = (Get-Date).ToUniversalTime().ToString('o'); hosts = $Results } |
        ConvertTo-Json -Depth 6 | ForEach-Object { Hide-PrivateText $_ } | Set-Content (Join-Path $ReportFolder "validation-$Environment-$stamp.json")

    Write-Summary "### $Title"
    Write-Summary ''
    Write-Summary '| Host | Result | Failed checks |'
    Write-Summary '| --- | --- | --- |'
    foreach ($name in $Results.Keys) {
        $failed = @($Results[$name] | Where-Object { -not $_.Ok })
        $detail = ($failed | ForEach-Object { "$($_.Name): $($_.Detail)" }) -join '<br>' -replace '\|', '/' -replace "`r?`n", ' '
        Write-Summary "| $name | $(if ($failed) { 'Failed' } else { 'Passed' }) | $detail |"
    }
    $custom = @(foreach ($name in $Results.Keys) { $Results[$name] | Where-Object Name -Like 'Script: *' | Select-Object @{ n = 'Host'; e = { $name } }, * })
    if (-not $custom) { return }
    Write-Summary ''
    Write-Summary '| Host | Your validation script | Result | Message |'
    Write-Summary '| --- | --- | --- | --- |'
    foreach ($item in $custom) {
        $detail = $item.Detail -replace '\|', '/' -replace "`r?`n", ' '
        Write-Summary "| $($item.Host) | $($item.Name -replace '^Script: ') | $(if ($item.Ok) { 'Passed' } else { 'Failed' }) | $detail |"
    }
}

function Get-FailedHosts { param($Results) @($Results.Keys | Where-Object { $Results[$_] | Where-Object { -not $_.Ok } }) }

# --- 1 and 2: Terraform -----------------------------------------------------------------------
# Hosts that an earlier run left unopened, because they failed or the run stopped. They may be switched off or
# set up with older code, so they are made again.
$leftOver = @(Get-ActiveHosts | Where-Object { $_.State -eq 'validating' -and $_.Sessions -eq 0 } | ForEach-Object { $_.Name })
Update-Hosts -Approved $Approved -Ignore $leftOver
$leftOver = @(Get-ActiveHosts | Where-Object { $_.State -eq 'validating' -and $_.Name -in $leftOver } | ForEach-Object { $_.Name })
if ($leftOver) {
    Write-Host "Making $($leftOver -join ', ') again, because an earlier run did not finish with it."
    Update-Hosts -Replace $leftOver
}

# --- 3: checks --------------------------------------------------------------------------------
$unopened = @(Get-ActiveHosts | Where-Object State -NE 'open')
if ($unopened) {
    Start-Hosts $unopened
    $results = Test-Hosts
    Write-Report $results 'Checks on new hosts'
    $failed = Get-FailedHosts $results

    # Only a brand-new host is rebuilt. Hosts reopened for a rollback may still have users.
    $rebuild = @($unopened | Where-Object { $_.Name -in $failed -and $_.State -eq 'validating' } | ForEach-Object { $_.Name })
    if ($rebuild -and $rebuild.Count -eq $failed.Count) {
        Write-Host "Rebuilding $($rebuild -join ', ')."
        Update-Hosts -Replace $rebuild
        Start-Hosts @(Get-ActiveHosts | Where-Object Name -In $rebuild)
        $results = Test-Hosts
        Write-Report $results 'Checks after rebuilding'
        $failed = Get-FailedHosts $results
    }
    if ($failed) { throw "These hosts did not pass and stay closed: $($failed -join ', '). Users are still on the current hosts." }

    # --- 4: open one, watch, open the rest ----------------------------------------------------
    $toOpen = @(Get-ActiveHosts | Where-Object State -NE 'open' | Sort-Object Name)
    $oldOpen = @(Get-SessionHosts $settings | Where-Object { $_.Generation -ne $active -and $_.State -eq 'open' })
    $alreadyOpen = @(Get-ActiveHosts | Where-Object State -EQ 'open')
    if ($oldOpen -and -not $alreadyOpen -and $toOpen) {
        $first = $toOpen[0]
        Open-SessionHost $settings $first
        Write-Summary "Opened $($first.Name) first. Watching it for $($settings.Rollout.canary_watch_minutes) minutes."
        $until = (Get-Date).AddMinutes([double]$settings.Rollout.canary_watch_minutes)
        do {
            Start-Sleep -Seconds $PollSeconds
            $now = Get-ActiveHosts | Where-Object Name -EQ $first.Name
            $health = Test-AvdHealth $now -NotJoined:(-not $settings.Features.entra_join)
            if (-not $health.Ok) {
                Close-SessionHost $settings $now 'validating'
                throw "$($first.Name) became unhealthy and was closed again. $($health.Detail) Users are still on the current hosts."
            }
        } while ((Get-Date) -lt $until)
        $toOpen = @($toOpen | Select-Object -Skip 1)
    }
    foreach ($item in $toOpen) { Open-SessionHost $settings $item }
}

# --- 5: drain the other generation ------------------------------------------------------------
# The tag decides, not drain mode: autoscale may drain an open host for the night.
$open = @(Get-ActiveHosts | Where-Object { $_.State -eq 'open' -and $_.Registered })
if ($open.Count -lt $expected) { throw "Only $($open.Count) of $expected hosts are open. The other generation stays open." }

$toDrain = @(Get-SessionHosts $settings | Where-Object { $_.Generation -ne $active -and $_.State -eq 'open' })
foreach ($item in $toDrain) { Close-SessionHost $settings $item 'draining' }

# A rollout that was rolled back leaves unopened hosts behind. Hand them to the retire workflow too.
foreach ($item in Get-SessionHosts $settings | Where-Object { $_.Generation -ne $active -and $_.State -eq 'validating' }) {
    Close-SessionHost $settings $item 'draining'
}

Write-Summary ''
Write-Summary "**$active** is active with $($open.Count) open host(s) on image $($rollout.session_hosts[$active].image_version)."
if (-not $settings.Features.entra_join) { Write-Summary 'The hosts are not joined to a directory, so users cannot connect to them.' }
if ($toDrain) {
    $sessions = ($toDrain | Measure-Object Sessions -Sum).Sum
    Write-Summary "Draining $($toDrain.Count) old host(s) with $sessions session(s). Those users keep working until they sign out."
}
