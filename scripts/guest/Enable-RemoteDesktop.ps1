# Runs on a host that is already closed to users in AVD. Lets the AVD agent start its listener.
$ErrorActionPreference = 'Stop'
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name 'fDenyTSConnections' -Value 0 -Type DWord
Write-Output 'Remote desktop is on.'
