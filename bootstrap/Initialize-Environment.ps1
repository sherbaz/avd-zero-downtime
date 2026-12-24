<#
.SYNOPSIS
One-time setup for one environment: state storage, GitHub's sign-in to Azure, and permissions.

.DESCRIPTION
It writes the results to config/<environment>.tfvars and switches the environment on. Commit that file afterwards.
With -HideIds, for a public repository, the IDs go to config/<environment>.private.tfvars instead. Git ignores that file,
and the script stores it as a secret in GitHub. Later runs do the same as long as the file exists.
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
    [string] $TokenIssuer = 'https://token.actions.githubusercontent.com',
    [switch] $HideIds
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '../scripts/AvdOps.psm1') -Force
$root = Split-Path $PSScriptRoot -Parent
$settingsFile = Join-Path $root "config/$Environment.tfvars"
$privateFile = Join-Path $root "config/$Environment.private.tfvars"
$settings = Get-AvdSettings $Environment
$gallery = $Environment -eq 'images'
if ($Environment -eq 'prod' -and -not $settings.Approvers) { throw 'Fill in "approvers" in config/prod.tfvars first. Production needs at least one.' }

if (-not $PSCmdlet.ShouldProcess("subscription $SubscriptionId and repository $Repository", "Set up '$Environment'")) { return }

function Set-ConfigValue {
    # Changes one value in a tfvars file and leaves comments and layout alone.
    param([string] $Name, [string] $Value, [string] $File = $settingsFile)
    $pattern = [regex]::new("(?m)^(\s*$Name\s*=\s*)(`"[^`"]*`"|true|false)")
    $text = Get-Content $File -Raw
    if ($pattern.Matches($text).Count -ne 1) { throw "Expected exactly one '$Name' in $File." }
    Set-Content $File $pattern.Replace($text, "`${1}$Value") -NoNewline
}

function Initialize-PrivateFile {
    # Copies the blocks that hold IDs from the tfvars file, unless the private file has them already.
    if (-not (Test-Path $privateFile)) { Set-Content $privateFile "# Not in Git. Run the setup script again after a change, to update the secret in GitHub.`n" -NoNewline }
    foreach ($block in 'azure', 'state') {
        if ((Get-Content $privateFile -Raw) -match "(?m)^$block\s*=") { continue }
        $text = [regex]::Match((Get-Content $settingsFile -Raw), "(?ms)^$block\s*=\s*\{.*?^\}").Value
        if (-not $text) { throw "There is no '$block' block in $settingsFile." }
        Add-Content $privateFile "`n$text"
    }
}

function Set-PrivateSecret {
    param([string[]] $GitHubEnvironments)
    $value = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((Get-Content $privateFile -Raw)))
    foreach ($name in $GitHubEnvironments) {
        $value | & gh secret set AVD_PRIVATE_SETTINGS --repo $Repository --env $name
        if ($LASTEXITCODE -ne 0) { throw "GitHub refused the secret for the environment '$name'." }
    }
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
    if (-not $assignRoles) { $leftToYou.Add("$Role | object ID $PrincipalId | $Scope"); return }
    # New identities take a moment to appear, for the look-up as well, so try for up to two minutes.
    for ($i = 1; ; $i++) {
        try {
            $existing = Invoke-Az @('role', 'assignment', 'list', '--assignee', $PrincipalId, '--role', $Role, '--scope', $Scope, '--query', '[].id', '--output', 'tsv')
            if ($existing) { return }
            $null = Invoke-Az (@('role', 'assignment', 'create', '--assignee-object-id', $PrincipalId, '--assignee-principal-type', 'ServicePrincipal',
                    '--role', $Role, '--scope', $Scope, '--output', 'none') + $Extra)
            return
        }
        catch { if ($i -ge 8) { throw }; Start-Sleep -Seconds 15 }
    }
}

if ($HideIds -or (Test-Path $privateFile)) { Initialize-PrivateFile; $idFile = $privateFile } else { $idFile = $settingsFile }

# With create = false, the script lists the roles at the end instead of assigning them.
$assignRoles = $settings.RoleAssignments.pipeline_identities.create
$leftToYou = [Collections.Generic.List[string]]::new()

$null = Invoke-Az @('account', 'set', '--subscription', $SubscriptionId)
$tenantId = (Invoke-Az @('account', 'show', '--query', 'tenantId', '--output', 'tsv')).Trim()
$subscriptionScope = "/subscriptions/$SubscriptionId"

Write-Host '1. Azure resource providers'
$providers = 'Compute', 'DesktopVirtualization', 'Insights', 'KeyVault', 'ManagedIdentity', 'Network', 'OperationalInsights', 'Storage'
foreach ($name in $providers) { $null = Invoke-Az @('provider', 'register', '--namespace', "Microsoft.$name", '--output', 'none') }
# A new subscription can take several minutes, and the next steps fail until the registration is done.
foreach ($name in $providers) { $null = Invoke-Az @('provider', 'register', '--namespace', "Microsoft.$name", '--wait', '--output', 'none') }

Write-Host '2. Storage for Terraform state'
$stateGroup = $settings.State.resource_group
$account = $settings.State.storage_account
if ($settings.State.use_existing_storage_account -and $account -eq 'CHANGE-ME') { throw "Fill in storage_account under state in config/$Environment.tfvars first, because use_existing_storage_account is true." }
if (-not $settings.State.use_existing_resource_group) {
    $null = Invoke-Az @('group', 'create', '--name', $stateGroup, '--location', $settings.Location, '--output', 'none')
}
if ($account -eq 'CHANGE-ME') {
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes("$SubscriptionId/$stateGroup"))).ToLower()
    $account = "stavdtf$($hash.Substring(0, 12))"
    Set-ConfigValue 'storage_account' "`"$account`"" $idFile
}
if (-not $settings.State.use_existing_storage_account) {
    $null = Invoke-Az @('storage', 'account', 'create', '--name', $account, '--resource-group', $stateGroup, '--location', $settings.Location,
        '--sku', 'Standard_ZRS', '--kind', 'StorageV2', '--min-tls-version', 'TLS1_2', '--allow-blob-public-access', 'false',
        '--allow-shared-key-access', 'false', '--output', 'none')
    $null = Invoke-Az @('storage', 'account', 'blob-service-properties', 'update', '--account-name', $account, '--resource-group', $stateGroup,
        '--enable-versioning', 'true', '--enable-delete-retention', 'true', '--delete-retention-days', '30', '--output', 'none')
}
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
# May assign only the roles that Terraform uses, so the pipeline cannot make anyone an owner of the subscription.
$allowed = [ordered]@{
    'Desktop Virtualization User' = '1d18fff3-a72a-46b5-b4a9-0b38a3cd7e63'
    'Desktop Virtualization User Session Operator' = 'ea4bfff8-7fb4-485a-aadd-d4129a0ffaa6'
    'Virtual Machine User Login' = 'fb879df8-f326-4884-b1cf-06f3ad86be52'
    'Virtual Machine Administrator Login' = '1c0163c0-47e6-4577-8991-ea5c82e286e4'
    'Storage File Data SMB Share Contributor' = '0c867c2a-1d8c-454a-a3db-ab2ea1bdc8bb'
    'Storage File Data SMB Share Elevated Contributor' = 'a7264617-510b-434b-a828-9731dc254ea7'
    'Key Vault Secrets User' = '4633458b-17de-408a-b874-0445c86b69e6'
    'Reader' = 'acdd72a7-3385-48ef-bd42-f606fba81ae7'
}
$list = $allowed.Values -join ', '
$condition = "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))" +
    " AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {$list}))"
# Not needed when the tfvars file leaves every role to you.
$terraformAssigns = $settings.RoleAssignments.GetEnumerator() | Where-Object { $_.Key -ne 'pipeline_identities' -and $_.Value.create }
if ($terraformAssigns) { Grant-Role $deploy.principalId 'Role Based Access Control Administrator' $subscriptionScope @('--condition', $condition, '--condition-version', '2.0') }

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
            if (-not $assignRoles) { $leftToYou.Add("Microsoft Graph: $name | object ID $($deploy.principalId)"); continue }
            $null = Invoke-Rest -Method POST -Uri "$graph/v1.0/servicePrincipals/$($deploy.principalId)/appRoleAssignments" -Resource $graph -Body @{
                principalId = $deploy.principalId; resourceId = $graphApp.id; appRoleId = $role.id
            }
        }
    }
    else { Write-Host '6. Skipped: Intune is off for this environment' }
}

if ($settings.Approvers) { Set-Approver "$Environment-approval" $settings.Approvers }

Write-Host "7. config/$Environment.tfvars"
Set-ConfigValue 'tenant_id' "`"$tenantId`"" $idFile
Set-ConfigValue 'subscription_id' "`"$SubscriptionId`"" $idFile
Set-ConfigValue 'deploy_client_id' "`"$($deploy.clientId)`"" $idFile
Set-ConfigValue 'plan_client_id' "`"$($plan.clientId)`"" $idFile
if ($idFile -eq $privateFile) { Set-PrivateSecret $Environment, "$Environment-operations", "$Environment-plan" }
Set-ConfigValue 'enabled' 'true'

Write-Host ''
if ($idFile -eq $privateFile) { Write-Host "The IDs are in config/$Environment.private.tfvars and in GitHub secrets. Keep that file, and do not commit it." }
Write-Host "Done. Commit the change to config/$Environment.tfvars. The pipeline deploys $Environment once it is on the main branch."
Write-Host "Object ID of the deploy identity: $($deploy.principalId)"
if ($leftToYou.Count) {
    Write-Host ''
    Write-Host 'Assign these before the first deployment, because role_assignments.pipeline_identities.create is false:'
    $leftToYou | ForEach-Object { Write-Host "  $_" }
    if ($terraformAssigns) { Write-Host "  Limit 'Role Based Access Control Administrator' to these roles: $($allowed.Keys -join ', ')." }
}
