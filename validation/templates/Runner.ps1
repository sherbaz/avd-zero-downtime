# TEMPLATE: a check that runs ON THE GITHUB RUNNER, in PowerShell 7, once for each new session host.
# Copy it to the validation folder, give it a clear name, and add it to validation.scripts in config/<environment>.tfvars:
#
#   { name = "VM size", file = "Test-VmSize.ps1", run_on = "runner", settings = { EXPECTED_SIZE = "Standard_D4as_v5" } },
#
# - "exit 0" passes. Any other exit code, an error or a timeout keeps the host closed to users.
# - The last line you write is the message in the report. The log can be public, so never write secrets.
# - A failed script is run again about every minute until time runs out, so it must be safe to repeat.
# - "az" is signed in as the pipeline, which may change things in the subscription. Only read.
# - A runner from GitHub cannot reach the private address of a host. Use a host script for that.
$ErrorActionPreference = 'Stop'

# Always there: AVD_ENVIRONMENT, AVD_HOST_NAME, AVD_HOST_POOL, AVD_RESOURCE_GROUP and AVD_IMAGE_VERSION.
# Every entry under "settings" is there too, by its own name.

# --- Your check starts here -------------------------------------------------------------------
$size = az vm show --resource-group $env:AVD_RESOURCE_GROUP --name $env:AVD_HOST_NAME --query hardwareProfile.vmSize --output tsv
if ($LASTEXITCODE -ne 0) {
    Write-Output "Azure did not return $env:AVD_HOST_NAME."
    exit 1
}
if ($size -ne $env:EXPECTED_SIZE) {
    Write-Output "The size is $size instead of $env:EXPECTED_SIZE."
    exit 1
}
# --- Your check ends here ---------------------------------------------------------------------

Write-Output "The size is $size."
exit 0
