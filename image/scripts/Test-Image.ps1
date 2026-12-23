# The image is published only if it is fully patched. Also records its Windows build for later checks.
$ErrorActionPreference = 'Stop'

$searcher = (New-Object -ComObject Microsoft.Update.Session).CreateUpdateSearcher()
$missing = @($searcher.Search("IsInstalled=0 and IsHidden=0 and Type='Software'").Updates |
        Where-Object { $_.Title -notlike '*Preview*' -and ($_.MsrcSeverity -or $_.Title -match 'Cumulative Update|Security') })
if ($missing) { throw "Updates are still missing: $(($missing | ForEach-Object { $_.Title }) -join '; ')" }

$pending = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' | Where-Object { Test-Path $_ }
if ($pending) { throw 'Windows is waiting for a restart.' }

$dsreg = (& dsregcmd.exe /status) -join "`n"
if ($dsreg -match 'AzureAdJoined\s*:\s*YES') { throw 'The image must not be joined to Entra ID.' }

$version = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
$build = "$($version.CurrentBuildNumber).$($version.UBR)"
Set-Content -Path 'C:\AVD\os-build.txt' -Value $build -NoNewline -Encoding ascii
Write-Output "Image passed on Windows build $build."
