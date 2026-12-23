# Install the customer's applications here. They become part of every host.
# Also list them under validation.applications in config/<environment>.tfvars, so each new host is checked for them.
$ErrorActionPreference = 'Stop'

# Example:
#   Invoke-WebRequest 'https://example.com/app.msi' -OutFile "$env:TEMP\app.msi" -UseBasicParsing
#   $p = Start-Process msiexec.exe -ArgumentList '/i', "$env:TEMP\app.msi", '/quiet', '/norestart' -Wait -PassThru
#   if ($p.ExitCode -notin 0, 3010) { throw "app.msi failed with $($p.ExitCode)" }

Write-Output 'No extra applications are configured.'
