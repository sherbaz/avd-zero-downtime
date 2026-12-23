<#
.SYNOPSIS
Ends the remaining sessions on draining hosts, after a final warning. Only an operator starts this.
#>
param([Parameter(Mandatory)] [string] $Environment, [ValidateRange(5, 240)] [int] $NoticeMinutes = 30)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment

$draining = @(Get-SessionHosts $settings | Where-Object { $_.State -eq 'draining' -and -not $_.AllowNewSession })
$sessions = @($draining | ForEach-Object { Get-UserSessions $settings $_ })
if (-not $sessions) { Write-Summary 'No sessions are left on old hosts.'; return }

foreach ($session in $sessions | Where-Object State -EQ 'Active') {
    Send-SessionMessage $session 'You will be signed out soon' "This desktop closes in $NoticeMinutes minutes. Please save your work and sign in again for an updated desktop."
}
Write-Summary "Warned the users of $($sessions.Count) session(s). Signing out in $NoticeMinutes minutes."
Start-Sleep -Seconds ($NoticeMinutes * 60)

$ended = 0
foreach ($item in $draining) {
    foreach ($session in @(Get-UserSessions $settings $item)) { Remove-UserSession $session; $ended++ }
}
Write-Summary "Signed out $ended session(s). The retire workflow will stop the empty hosts."
