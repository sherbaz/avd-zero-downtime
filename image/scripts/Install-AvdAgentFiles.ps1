# Stages the AVD agent installers. They are not installed here: each host registers itself on first boot.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
New-Item -Path 'C:\AVD' -ItemType Directory -Force | Out-Null

$files = @{
    'C:\AVD\AvdAgent.msi'      = 'https://go.microsoft.com/fwlink/?linkid=2310011'
    'C:\AVD\AvdBootLoader.msi' = 'https://go.microsoft.com/fwlink/?linkid=2311028'
}
foreach ($path in $files.Keys) {
    Invoke-WebRequest $files[$path] -OutFile $path -UseBasicParsing
    $signature = Get-AuthenticodeSignature $path
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        throw "$path does not have a valid Microsoft signature."
    }
}
