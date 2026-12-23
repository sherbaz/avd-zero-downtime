<#
.SYNOPSIS
One-time setup for one environment: state storage, GitHub's sign-in to Azure, and permissions.

.DESCRIPTION
It writes the results to config/<environment>.tfvars and switches the environment on. Commit that file afterwards.
Run it on your own computer after "az login" and "gh auth login". You need Owner on the subscription.
With the Intune feature on, you also need to be able to grant Microsoft Graph permissions
(Privileged Role Administrator). It is safe to run again.

.EXAMPLE
./bootstrap/Initialize-Environment.ps1 -Environment test -Repository contoso/avd -SubscriptionId 0000...
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)] [ValidateSet('images', 'test', 'nonprod', 'prod')] [string] $Environment,
    [Parameter(Mandatory)] [string] $Repository,
    [Parameter(Mandatory)] [string] $SubscriptionId,
    [ValidateSet('auto', 'names', 'ids')] [string] $SubjectFormat = 'auto',
    # Differs when your enterprise uses its own issuer or has its data on ghe.com. See docs/production.md, step 2.
    [string] $TokenIssuer = 'https://token.actions.githubusercontent.com'
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../scripts/AvdOps.psm1') -Force
$root = Split-Path $PSScriptRoot -Parent
$settingsFile = Join-Path $root "config/$Environment.tfvars"
$settings = Get-AvdSettings $Environment
$gallery = $Environment -eq 'images'
if ($Environment -eq 'prod' -and -not $settings.Approvers) { throw 'Fill in "approvers" in config/prod.tfvars first. Production needs at least one.' }

if (-not $PSCmdlet.ShouldProcess("subscription $SubscriptionId and repository $Repository", "Set up '$Environment'")) { return }

function Set-ConfigValue {
    # Changes one value in the tfvars file and leaves comments and layout alone.
    param([string] $Name, [string] $Value)
    $pattern = [regex]::new("(?m)^(\s*$Name\s*=\s*)(`"[^`"]*`"|true|false)")
    $text = Get-Content $settingsFile -Raw
    if ($pattern.Matches($text).Count -ne 1) { throw "Expected exactly one '$Name' in $settingsFile." }
    Set-Content $settingsFile $pattern.Replace($text, "`${1}$Value") -NoNewline
}

function Invoke-Gh {
    $output = & gh @args
    if ($LASTEXITCODE -ne 0) { throw "gh $($args[0..1] -join ' ') failed." }
    $output -join "`n"
}

function Set-GitHubEnvironment {
    # Creates or replaces a GitHub environment. Only the main branch may use it, unless AnyBranch is set.
    param([string] $Name, [switch] $AnyBranch, [object[]] $Reviewers = @())
    $path = "repos/$Repository/environments/$Name"
    $body = @{ deployment_branch_policy = if ($AnyBranch) { $null } else { @{ protected_branches = $false; custom_branch_policies = $true } } }
    if ($Reviewers) { $body.reviewers = $Reviewers }
    $null = $body | ConvertTo-Json -Depth 5 | & gh api --method PUT $path --input -
    if ($LASTEXITCODE -ne 0) { throw "GitHub refused the environment '$Name'. Private repositories need a paid plan, and required reviewers need GitHub Enterprise." }
    if ($AnyBranch) { return }
    $branches = Invoke-Gh api "$path/deployment-branch-policies" --jq '.branch_policies[].name'
    if (($branches -split "`n") -notcontains 'main') { $null = Invoke-Gh api --method POST "$path/deployment-branch-policies" -f name=main -f type=branch }
}

function Set-Approver {
    # Makes users ("name") and teams ("organisation/team") required reviewers. One approval is enough.
    param([string] $Name, [string[]] $Approvers)
    $reviewers = foreach ($approver in $Approvers) {
        $organisation, $team = $approver -split '/', 2
        if ($team) { @{ type = 'Team'; id = [long](Invoke-Gh api "orgs/$organisation/teams/$team" --jq '.id') } }
        else { @{ type = 'User'; id = [long](Invoke-Gh api "users/$approver" --jq '.id') } }
    }
    Set-GitHubEnvironment $Name -Reviewers @($reviewers)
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
$stateGroup = $settings.State.resource_group
$account = $settings.State.storage_account
$null = Invoke-Az @('group', 'create', '--name', $stateGroup, '--location', $settings.Location, '--output', 'none')
if ($account -eq 'CHANGE-ME') {
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$SubscriptionId/$stateGroup"))).ToLower()
    $account = "stavdtf$($hash.Substring(0, 12))"
    Set-ConfigValue 'storage_account' "`"$account`""
}
$null = Invoke-Az @('storage', 'account', 'create', '--name', $account, '--resource-group', $stateGroup, '--location', $settings.Location,
    '--sku', 'Standard_ZRS', '--kind', 'StorageV2', '--min-tls-version', 'TLS1_2', '--allow-blob-public-access', 'false',
    '--allow-shared-key-access', 'false', '--output', 'none')
$null = Invoke-Az @('storage', 'account', 'blob-service-properties', 'update', '--account-name', $account, '--resource-group', $stateGroup,
    '--enable-versioning', 'true', '--enable-delete-retention', 'true', '--delete-retention-days', '30', '--output', 'none')
$null = Invoke-Az @('storage', 'container-rm', 'create', '--name', $settings.State.container, '--storage-account', $account, '--resource-group', $stateGroup, '--output', 'none')
$containerScope = "$subscriptionScope/resourceGroups/$stateGroup/providers/Microsoft.Storage/storageAccounts/$account/blobServices/default/containers/$($settings.State.container)"

Write-Host '3. GitHub sign-in to Azure, without a stored secret'
$repo = Invoke-Gh api "repos/$Repository" | ConvertFrom-Json
if ($SubjectFormat -eq 'auto') {
    # GitHub changed the subject for repositories created, renamed or transferred after this date.
    $SubjectFormat = if ([datetime]$repo.created_at -gt [datetime]'2026-07-15') { 'ids' } else { 'names' }
}
$subject = if ($SubjectFormat -eq 'ids') { "repo:$($repo.owner.login)@$($repo.owner.id)/$($repo.name)@$($repo.id)" } else { "repo:$($repo.full_name)" }

# Environments that exist are left alone, so that rules you added stay.
$present = (Invoke-Gh api "repos/$Repository/environments?per_page=100" --jq '.environments[].name') -split "`n"

function New-PipelineIdentity {
    param([string] $Name, [string[]] $GitHubEnvironments)
    $identity = Invoke-Az @('identity', 'create', '--name', $Name, '--resource-group', $stateGroup, '--location', $settings.Location, '--output', 'json') | ConvertFrom-Json
    foreach ($item in $GitHubEnvironments) {
        if ($present -notcontains $item) { Set-GitHubEnvironment $item -AnyBranch:($item -like '*-plan') }
        $null = Invoke-Az @('identity', 'federated-credential', 'create', '--name', "github-$item", '--identity-name', $Name, '--resource-group', $stateGroup,
            '--issuer', $TokenIssuer, '--subject', "${subject}:environment:$item", '--audiences', 'api://AzureADTokenExchange', '--output', 'none')
    }
    $identity
}

$deploy = New-PipelineIdentity "id-avd-$Environment-deploy" @($Environment, "$Environment-operations")

Write-Host '4. Azure permissions'
Grant-Role $deploy.principalId 'Contributor' $subscriptionScope
Grant-Role $deploy.principalId 'Storage Blob Data Contributor' $containerScope
# May assign only the four roles that Terraform uses, so the pipeline cannot make anyone an administrator.
$allowed = '1d18fff3-a72a-46b5-b4a9-0b38a3cd7e63', 'fb879df8-f326-4884-b1cf-06f3ad86be52', '0c867c2a-1d8c-454a-a3db-ab2ea1bdc8bb', 'acdd72a7-3385-48ef-bd42-f606fba81ae7'
$list = $allowed -join ', '
$condition = "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))" +
    " AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))"
Grant-Role $deploy.principalId 'Role Based Access Control Administrator' $subscriptionScope @('--condition', $condition, '--condition-version', '2.0')

# Reads only. Pull requests plan with it, without refreshing from Azure.
$plan = New-PipelineIdentity "id-avd-$Environment-plan" @("$Environment-plan")
Grant-Role $plan.principalId 'Reader' $subscriptionScope
Grant-Role $plan.principalId 'Storage Blob Data Reader' $containerScope

if (-not $gallery) {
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

if ($settings.Approvers) { Set-Approver "$Environment-approval" $settings.Approvers }

Write-Host "7. config/$Environment.tfvars"
Set-ConfigValue 'tenant_id' "`"$tenantId`""
Set-ConfigValue 'subscription_id' "`"$SubscriptionId`""
Set-ConfigValue 'deploy_client_id' "`"$($deploy.clientId)`""
Set-ConfigValue 'plan_client_id' "`"$($plan.clientId)`""
Set-ConfigValue 'enabled' 'true'

Write-Host ''
Write-Host "Done. Commit the change to config/$Environment.tfvars. The pipeline deploys $Environment once it is on the main branch."
Write-Host "Object ID of the deploy identity: $($deploy.principalId)"
