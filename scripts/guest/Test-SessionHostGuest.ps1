# Runs on a host and prints one JSON object. Azure returns at most 4 KB of output, so results stay short.
param([Parameter(Mandatory)] [string] $Config)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$settings = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Config)) | ConvertFrom-Json
$checks = New-Object System.Collections.Generic.List[object]

function Add-Check {
    param([string] $Name, [scriptblock] $Test)
    try {
        $problem = & $Test
        $ok = [string]::IsNullOrEmpty("$problem")
        $detail = if ($ok) { '' } else { "$problem" }
    }
    catch { $ok = $false; $detail = "$($_.Exception.Message)" }
    if ($detail.Length -gt 160) { $detail = $detail.Substring(0, 160) }
    $checks.Add([pscustomobject]@{ n = $Name; ok = $ok; d = $detail })
}

function Get-RegistryValue {
    param([string] $Path, [string] $Name)
    (Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue).$Name
}

Add-Check 'Host configuration' {
    $stage = Get-RegistryValue 'HKLM:\SOFTWARE\AvdPipeline' 'Stage'
    if ($stage -ne 'registered') { "Setup stage is '$stage'. $(Get-RegistryValue 'HKLM:\SOFTWARE\AvdPipeline' 'Error')" }
}

Add-Check 'Patch level' {
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $build = [version]"$(Get-RegistryValue $key 'CurrentBuildNumber').$(Get-RegistryValue $key 'UBR')"
    if ($build -lt [version]$settings.minimumBuild) { "Build $build is older than $($settings.minimumBuild)." }
}

Add-Check 'No restart pending' {
    $pending = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    ) | Where-Object { Test-Path $_ }
    if ($pending) { 'Windows is waiting for a restart.' }
}

$dsreg = (& dsregcmd.exe /status) -join "`n"
Add-Check 'Entra ID join' {
    $joined = $dsreg -match 'AzureAdJoined\s*:\s*YES'
    if ($settings.features.entra_join -and -not $joined) { 'The host is not joined to Entra ID.' }
    elseif (-not $settings.features.entra_join -and $joined) { 'The host is joined to Entra ID, but entra_join is off.' }
}

if ($settings.features.intune) {
    Add-Check 'Intune enrolment' { if ($dsreg -notmatch 'MdmUrl\s*:\s*https') { 'The host is not enrolled in Intune.' } }
}

Add-Check 'Defender' {
    $status = Get-MpComputerStatus
    if (-not $status.AntivirusEnabled) { 'Defender antivirus is off.' }
    elseif (-not $status.RealTimeProtectionEnabled) { 'Real-time protection is off.' }
    elseif ($status.AntivirusSignatureAge -gt 3) { "Signatures are $($status.AntivirusSignatureAge) days old." }
}

if ($settings.features.fslogix) {
    Add-Check 'FSLogix' {
        $service = Get-Service -Name frxsvc -ErrorAction SilentlyContinue
        if (-not $service) { 'FSLogix is not installed.' }
        elseif ($service.Status -ne 'Running') { "The FSLogix service is $($service.Status)." }
        elseif ((Get-RegistryValue 'HKLM:\SOFTWARE\FSLogix\Profiles' 'Enabled') -ne 1) { 'FSLogix profiles are not enabled.' }
    }
    Add-Check 'Profile share' {
        $server = ("$(@(Get-RegistryValue 'HKLM:\SOFTWARE\FSLogix\Profiles' 'VHDLocations')[0])" -split '\\')[2]
        if (-not $server) { 'No profile share is configured.' }
        elseif (-not (Test-NetConnection $server -Port 445 -InformationLevel Quiet -WarningAction SilentlyContinue)) { "$server does not answer on port 445." }
    }
}

$sharedDrives = Get-RegistryValue 'HKLM:\SOFTWARE\AvdPipeline' 'SharedDrives'
if ($sharedDrives) {
    Add-Check 'Shared storage' {
        $servers = $sharedDrives -split ';' | ForEach-Object { ($_ -split '\\')[2] } | Sort-Object -Unique
        $failed = $servers | Where-Object { -not (Test-NetConnection $_ -Port 445 -InformationLevel Quiet -WarningAction SilentlyContinue) }
        if ($failed) { "No answer on port 445: $($failed -join ', ')." }
    }
}

Add-Check 'Required addresses' {
    $failed = 'login.microsoftonline.com', 'rdweb.wvd.microsoft.com', 'rdbroker.wvd.microsoft.com' |
        Where-Object { -not (Test-NetConnection $_ -Port 443 -InformationLevel Quiet -WarningAction SilentlyContinue) }
    if ($failed) { "Not reachable: $($failed -join ', ')." }
}

foreach ($app in @($settings.applications)) {
    if (-not $app) { continue }
    Add-Check "App: $($app.name)" {
        if (-not (Test-Path -LiteralPath $app.path)) { "$($app.path) is missing." }
        elseif ($app.test_command) {
            $process = Start-Process cmd.exe -ArgumentList '/c', $app.test_command -WindowStyle Hidden -PassThru
            if (-not $process.WaitForExit(60000)) { $process.Kill(); 'The test command did not finish in 60 seconds.' }
            elseif ($process.ExitCode -ne 0) { "The test command returned $($process.ExitCode)." }
        }
    }
}

Write-Output ('AVDRESULT:' + (ConvertTo-Json -InputObject $checks.ToArray() -Compress))
