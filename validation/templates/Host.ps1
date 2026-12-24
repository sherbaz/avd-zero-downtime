# TEMPLATE: a check that runs ON each new session host, in Windows PowerShell 5.1, as SYSTEM.
# Copy it to the validation folder, give it a clear name, and add it to validation.scripts in config/<environment>.tfvars:
#
#   { name = "Print service", file = "Test-PrintService.ps1", run_on = "host", settings = { SERVICE = "Spooler" } },
#
# - "exit 0" passes. Any other exit code, an error or a timeout keeps the host closed to users.
# - The last line you write is the message in the report. The report can be public, so never write secrets.
# - A failed script is run again about every minute until time runs out, so it must be safe to repeat.
# - To try it, set the variable by hand and run it on any Windows machine:  $env:SERVICE = 'Spooler'; ./Test-PrintService.ps1
$ErrorActionPreference = 'Stop'

# Always there: AVD_ENVIRONMENT, AVD_HOST_NAME, AVD_HOST_POOL, AVD_RESOURCE_GROUP and AVD_IMAGE_VERSION.
# Every entry under "settings" is there too, by its own name.
$serviceName = $env:SERVICE

# --- Your check starts here -------------------------------------------------------------------
$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if (-not $service) {
    Write-Output "The service $serviceName is not installed."
    exit 1
}
if ($service.Status -ne 'Running') {
    Write-Output "The service $serviceName is $($service.Status)."
    exit 1
}
# --- Your check ends here ---------------------------------------------------------------------

Write-Output "The service $serviceName is running."
exit 0
