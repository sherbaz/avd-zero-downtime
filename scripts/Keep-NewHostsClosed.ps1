# Runs beside "terraform apply". Closes each new host to users as soon as it registers with AVD.
# This is the second safeguard: new hosts also register with remote desktop switched off.
param([Parameter(Mandatory)] [string] $Environment)

Import-Module (Join-Path $PSScriptRoot 'AvdOps.psm1') -Force
$settings = Get-AvdSettings $Environment
$closed = @{}
while ($true) {
    try {
        foreach ($item in Get-SessionHosts $settings | Where-Object { $_.State -eq 'validating' -and $_.Registered -and $_.AllowNewSession }) {
            Set-AllowNewSession $settings $item.RecordName $false
            if (-not $closed[$item.Name]) { Write-Host "Closed $($item.Name) to users."; $closed[$item.Name] = $true }
        }
    }
    catch { Write-Warning "Will try again: $($_.Exception.Message)" }
    Start-Sleep -Seconds 5
}
