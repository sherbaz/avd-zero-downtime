<#
.SYNOPSIS
One-time setup for one environment: state storage, GitHub's sign-in to Azure, permissions and GitHub variables.

.DESCRIPTION
Run it on your own computer after "az login" and "gh auth login". You need Owner on the subscription.
With the Intune feature on, you also need to be able to grant Microsoft Graph permissions
(Privileged Role Administrator). It is safe to run again.

.EXAMPLE
./bootstrap/Initialize-Environment.ps1 -Environment lab -Repository contoso/avd -SubscriptionId 0000...
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [string] $Environment,
    [Parameter(Mandatory)] [string] $Repository,
    [Parameter(Mandatory)] [string] $SubscriptionId,
    [ValidateSet('auto', 'names', 'ids')] [string] $SubjectFormat = 'auto'
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../scripts/AvdOps.psm1') -Force
$root = Split-Path $PSScriptRoot -Parent
$settingsFile = Join-Path $root "environments/$Environment/environment.json"
$raw = Get-Content $settingsFile -Raw | ConvertFrom-Json
$settings = Get-AvdSettings $Environment
$gallery = $Environment -eq 'images'

if (-not $PSCmdlet.ShouldProcess("subscription $SubscriptionId and repository $Repository", "Set up '$Environment'")) { return }

function Invoke-Gh {
    $output = & gh @args
    if ($LASTEXITCODE -ne 0) { throw "gh $($args[0..1] -join ' ') failed." }
    $output -join "`n"
}

function Grant-Role {
    param([string] $PrincipalId, [string] $Role, [string] $Scope, [string[]] $Extra = @())
    $existing = Invoke-Az @('role', 'assignment', 'list', '--assignee', $PrincipalId, '--role', $Role, '--scope', $Scope, '--query', '[].id', '--output', 'tsv')
    if ($existing) { return }
    # New identities take a moment to appear, so try for up to two minutes.
    for ($i = 1; ; $i++) {
        try {
            $null = Invoke-Az (@('role', 'assignment', 'create', '--assignee-object-id', $PrincipalId, '--assignee-principal-type', 'ServicePrincipal',
                    '--role', $Role, '--scope', $Scope, '--output', 'none') + $Extra)
            return
        }
        catch { if ($i -ge 8) { throw }; Start-Sleep -Seconds 15 }
    }
}

$null = Invoke-Az @('account', 'set', '--subscription', $SubscriptionId)
$tenantId = (Invoke-Az @('account', 'show', '--query', 'tenantId', '--output', 'tsv')).Trim()
$subscriptionScope = "/subscriptions/$SubscriptionId"

Write-Host '1. Azure resource providers'
foreach ($name in 'Compute', 'DesktopVirtualization', 'Insights', 'KeyVault', 'ManagedIdentity', 'Network', 'OperationalInsights', 'Storage') {
    $null = Invoke-Az @('provider', 'register', '--namespace', "Microsoft.$name", '--output', 'none')
}

Write-Host '2. Storage for Terraform state'
$stateGroup = $raw.state.resource_group
$account = $raw.state.storage_account
$null = Invoke-Az @('group', 'create', '--name', $stateGroup, '--location', $raw.location, '--output', 'none')
if ($account -eq 'CHANGE-ME') {
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$SubscriptionId/$stateGroup"))).ToLower()
    $account = "stavdtf$($hash.Substring(0, 12))"
    $text = [regex]::new('"storage_account": "CHANGE-ME"').Replace((Get-Content $settingsFile -Raw), "`"storage_account`": `"$account`"", 1)
    Set-Content $settingsFile $text -NoNewline
}
$null = Invoke-Az @('storage', 'account', 'create', '--name', $account, '--resource-group', $stateGroup, '--location', $raw.location,
    '--sku', 'Standard_ZRS', '--kind', 'StorageV2', '--min-tls-version', 'TLS1_2', '--allow-blob-public-access', 'false',
    '--allow-shared-key-access', 'false', '--output', 'none')
$null = Invoke-Az @('storage', 'account', 'blob-service-properties', 'update', '--account-name', $account, '--resource-group', $stateGroup,
    '--enable-versioning', 'true', '--enable-delete-retention', 'true', '--delete-retention-days', '30', '--output', 'none')
$null = Invoke-Az @('storage', 'container-rm', 'create', '--name', $raw.state.container, '--storage-account', $account, '--resource-group', $stateGroup, '--output', 'none')
$containerScope = "$subscriptionScope/resourceGroups/$stateGroup/providers/Microsoft.Storage/storageAccounts/$account/blobServices/default/containers/$($raw.state.container)"

Write-Host '3. GitHub sign-in to Azure, without a stored secret'
$repo = Invoke-Gh api "repos/$Repository" | ConvertFrom-Json
if ($SubjectFormat -eq 'auto') {
    # GitHub changed the subject for repositories created, renamed or transferred after this date.
    $SubjectFormat = if ([datetime]$repo.created_at -gt [datetime]'2026-07-15') { 'ids' } else { 'names' }
}
$subject = if ($SubjectFormat -eq 'ids') { "repo:$($repo.owner.login)@$($repo.owner.id)/$($repo.name)@$($repo.id)" } else { "repo:$($repo.full_name)" }

function New-PipelineIdentity {
    param([string] $Name, [string[]] $GitHubEnvironments)
    $identity = Invoke-Az @('identity', 'create', '--name', $Name, '--resource-group', $stateGroup, '--location', $raw.location, '--output', 'json') | ConvertFrom-Json
    foreach ($item in $GitHubEnvironments) {
        $null = Invoke-Gh api --method PUT "repos/$Repository/environments/$item"
        $null = Invoke-Az @('identity', 'federated-credential', 'create', '--name', "github-$item", '--identity-name', $Name, '--resource-group', $stateGroup,
            '--issuer', 'https://token.actions.githubusercontent.com', '--subject', "${subject}:environment:$item", '--audiences', 'api://AzureADTokenExchange', '--output', 'none')
        $null = Invoke-Gh variable set AZURE_CLIENT_ID --env $item --repo $Repository --body $identity.clientId
        $null = Invoke-Gh variable set AZURE_TENANT_ID --env $item --repo $Repository --body $tenantId
        $null = Invoke-Gh variable set AZURE_SUBSCRIPTION_ID --env $item --repo $Repository --body $SubscriptionId
    }
    $identity
}

$deployEnvironments = if ($gallery) { @('images') } else { @($Environment, "$Environment-operations") }
$deploy = New-PipelineIdentity "id-avd-$Environment-deploy" $deployEnvironments

Write-Host '4. Azure permissions'
Grant-Role $deploy.principalId 'Contributor' $subscriptionScope
Grant-Role $deploy.principalId 'Storage Blob Data Contributor' $containerScope
# May assign only the four roles that Terraform uses, so the pipeline cannot make anyone an administrator.
$allowed = '1d18fff3-a72a-46b5-b4a9-0b38a3cd7e63', 'fb879df8-f326-4884-b1cf-06f3ad86be52', '0c867c2a-1d8c-454a-a3db-ab2ea1bdc8bb', 'acdd72a7-3385-48ef-bd42-f606fba81ae7'
$list = $allowed -join ', '
$condition = "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))" +
    " AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))"
Grant-Role $deploy.principalId 'Role Based Access Control Administrator' $subscriptionScope @('--condition', $condition, '--condition-version', '2.0')

if (-not $gallery) {
    # Reads state only. Pull request plans run without refreshing from Azure.
    $plan = New-PipelineIdentity "id-avd-$Environment-plan" @("$Environment-plan")
    Grant-Role $plan.principalId 'Reader' $subscriptionScope
    Grant-Role $plan.principalId 'Storage Blob Data Reader' $containerScope

    Write-Host '5. Power permission for AVD itself (autoscale and Start VM on Connect)'
    $avd = (Invoke-Az @('ad', 'sp', 'list', '--filter', "appId eq '9cdead84-a844-4324-93f2-b2e6bb768d07'", '--query', '[0].id', '--output', 'tsv')).Trim()
    if (-not $avd) { throw 'This tenant has no Azure Virtual Desktop service principal yet. Wait a few minutes after step 1 and run this again.' }
    Grant-Role $avd 'Desktop Virtualization Power On Off Contributor' $subscriptionScope

    $graph = 'https://graph.microsoft.com'
    if ($settings.Features.intune) {
        Write-Host '6. Microsoft Graph permissions for the Intune checks and record clean-up'
        $graphApp = Invoke-Rest -Uri "$graph/v1.0/servicePrincipals(appId='00000003-0000-0000-c000-000000000000')" -Resource $graph
        $granted = @(Invoke-RestList "$graph/v1.0/servicePrincipals/$($deploy.principalId)/appRoleAssignments" -Resource $graph | Where-Object { $_ })
        foreach ($name in 'DeviceManagementManagedDevices.ReadWrite.All', 'DeviceManagementConfiguration.Read.All', 'Device.ReadWrite.All') {
            $role = $graphApp.appRoles | Where-Object value -EQ $name
            if ($granted.appRoleId -contains $role.id) { continue }
            $null = Invoke-Rest -Method POST -Uri "$graph/v1.0/servicePrincipals/$($deploy.principalId)/appRoleAssignments" -Resource $graph -Body @{
                principalId = $deploy.principalId; resourceId = $graphApp.id; appRoleId = $role.id
            }
        }
    }
    else { Write-Host '6. Skipped: Intune is off for this environment' }
}

if (-not $gallery) {
    # The workflows stay idle until this variable exists.
    $variables = Invoke-Gh variable list --repo $Repository --json name | ConvertFrom-Json
    if ($variables.name -notcontains 'AVD_ENVIRONMENTS') {
        $null = Invoke-Gh variable set AVD_ENVIRONMENTS --repo $Repository --body (ConvertTo-Json @($Environment) -Compress)
    }
}

Write-Host ''
Write-Host "Done. Commit the change to environments/$Environment/environment.json."
if (-not $gallery) { Write-Host "In GitHub, add required reviewers to the '$Environment' environment if your plan supports it." }
