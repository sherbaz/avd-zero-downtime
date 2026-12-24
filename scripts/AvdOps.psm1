# Shared functions for the pipeline and the operations workflows.
# Everything talks to Azure through the Azure CLI, so the scripts also run on a laptop after "az login".

$ErrorActionPreference = 'Stop'
$script:RepoRoot = Split-Path $PSScriptRoot -Parent
# The tests point this at their own settings.
$script:ConfigRoot = if ($env:AVD_CONFIG_ROOT) { $env:AVD_CONFIG_ROOT } else { Join-Path $script:RepoRoot 'config' }
$script:LastLogin = Get-Date
$script:AvdApi = '2024-04-03'
$script:ComputeApi = '2024-07-01'
$script:ExclusionTag = 'avd-autoscale-exclude'
$script:GenerationTag = 'avd-generation'
$script:HostPoolTag = 'avd-host-pool'

#region Settings

function Get-EnvironmentNames {
    # In the order the pipeline deploys them. "images" is the shared gallery.
    'images', 'test', 'nonprod', 'prod'
}

function Get-EnvironmentStacks {
    # The folders under terraform/ that make up an environment, in the order they are applied.
    param([Parameter(Mandatory)] [string] $Environment)
    if ($Environment -eq 'images') { 'image-gallery' } else { 'infrastructure', 'session-hosts' }
}

function Get-VarFileArguments {
    # The tfvars files of an environment. Later files win.
    param([Parameter(Mandatory)] [string] $Environment)
    foreach ($name in 'common.tfvars', "$Environment.tfvars", "$Environment.private.tfvars", "$Environment.hosts.tfvars.json") {
        $path = Join-Path $script:ConfigRoot $name
        if (Test-Path $path) { "-var-file=$path" }
        elseif ($name -eq "$Environment.tfvars") { throw "There is no $name in the config folder." }
    }
}

function Import-PrivateSettings {
    # Writes the settings that are kept in a GitHub secret, not in the repository, to a file that Git ignores.
    # GitHub hides each value in the log from here on. The secret is Base64, because GitHub hides every line of a
    # longer text, also a line that is only a bracket.
    param([Parameter(Mandatory)] [string] $Environment, [Parameter(Mandatory)] [string] $Secret)
    $path = Join-Path $script:ConfigRoot "$Environment.private.tfvars"
    Set-Content $path ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Secret))) -NoNewline
    if ($env:GITHUB_ACTIONS) { Get-PrivateValues | ForEach-Object { Write-Host "::add-mask::$_" } }
}

function Get-PrivateValues {
    # Every longer text in the private files. Longest first, so that no part of a value is left over.
    foreach ($file in Get-ChildItem $script:ConfigRoot -Filter '*.private.tfvars' -File) {
        $text = (Get-Content $file.FullName | Where-Object { $_ -notmatch '^\s*(#|//)' }) -join "`n"
        [regex]::Matches($text, '"([^"\r\n]{8,})"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -ne 'CHANGE-ME' }
    }
}

function Hide-PrivateText {
    # Removes private values from text that others can read. Does nothing when there are no private settings.
    param([AllowEmptyString()] [AllowNull()] [string] $Text)
    if (-not $Text -or -not (Test-Path (Join-Path $script:ConfigRoot '*.private.tfvars'))) { return $Text }
    foreach ($value in Get-PrivateValues | Sort-Object Length -Descending -Unique) { $Text = $Text -replace [regex]::Escape($value), '***' }
    # Azure tells anyone who asks which tenant a Key Vault or storage account belongs to, so their names go too.
    $Text = $Text -replace '\[id=[^\]]*\]', '[id=***]' -replace '(?i)\b(vaults|storageAccounts)/[\w-]+', '$1/***'
    $Text = $Text -replace '(?i)\bkv-[a-z0-9-]+', '***' -replace '(?i)[a-z0-9-]+(\.privatelink)?\.(vault\.azure\.net|(blob|file|dfs|queue|table)\.core\.windows\.net)', '***.$2'
    $Text -replace '(?i)(storage_account_name|"?name"?)(\s*[=:]\s*)"st[a-z0-9]{6,}"', '$1$2"***"'
}

function Get-AvdSettings {
    # Lets Terraform read the tfvars files, so the defaults and checks exist only once, in variables.tf.
    param([Parameter(Mandatory)] [string] $Environment)

    # Only reads settings, so its temporary folder is also needed in a dry run of the setup script.
    $WhatIfPreference = $false
    $stack = @(Get-EnvironmentStacks $Environment)[0]
    $files = @(Get-VarFileArguments $Environment)
    $folder = Join-Path ([IO.Path]::GetTempPath()) "avd-settings-$([guid]::NewGuid())"
    $null = New-Item $folder -ItemType Directory
    try {
        # Variables and locals alone need no providers, state or sign-in.
        foreach ($name in 'variables.tf', 'locals.tf') {
            $source = Join-Path $script:RepoRoot "terraform/$stack/$name"
            if (Test-Path $source) { Copy-Item $source $folder }
        }
        $names = 'environment', 'enabled', 'location', 'azure', 'state', 'gallery', 'role_assignments'
        $names += if ($Environment -eq 'images') { , 'image_build' } else { 'approvers', 'allow_destroy', 'image', 'rollout', 'validation' }
        $fields = @($names | ForEach-Object { "$_ = var.$_" })
        if ($Environment -ne 'images') { $fields += 'features = local.features', 'names = local.names', 'log_analytics_id = local.log_analytics_id' }
        $errorFile = Join-Path $folder 'error.txt'
        $output = "jsonencode({ $($fields -join ', ') })" | & terraform "-chdir=$folder" console @files 2>$errorFile
        if ($LASTEXITCODE -ne 0 -or -not $output) { throw "The settings of '$Environment' are not valid. $(Hide-PrivateText (Get-Content $errorFile -Raw))" }
    }
    finally { Remove-Item $folder -Recurse -Force }

    # The console prints JSON inside a quoted string.
    $raw = ($output -join '') | ConvertFrom-Json | ConvertFrom-Json -AsHashtable
    if ($raw.environment -ne $Environment) { throw "config/$Environment.tfvars sets environment to '$($raw.environment)'." }

    [pscustomobject]@{
        Environment      = $Environment
        Enabled          = [bool]$raw.enabled
        Location         = $raw.location
        Azure            = $raw.azure
        State            = $raw.state
        Gallery          = $raw.gallery
        ImageBuild       = $raw['image_build']
        Approvers        = @($raw['approvers'])
        AllowDestroy     = [bool]$raw['allow_destroy']
        Features         = $raw['features']
        Rollout          = $raw['rollout']
        Validation       = $raw['validation']
        Image            = $raw['image']
        HostPool         = $raw['names']?['host_pool']
        CoreGroup        = $raw['names']?['core_rg']
        HostsGroup       = $raw['names']?['hosts_rg']
        LogAnalyticsId   = $raw['log_analytics_id']
        RoleAssignments  = $raw['role_assignments']
        RolloutFile      = Join-Path $script:ConfigRoot "$Environment.hosts.tfvars.json"
    }
}

function Get-RolloutFile {
    param([Parameter(Mandatory)] [string] $Path)
    Get-Content $Path -Raw | ConvertFrom-Json -AsHashtable
}

function Set-RolloutFile {
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] $Content)
    $ordered = [ordered]@{ active_generation = $Content.active_generation; session_hosts = [ordered]@{} }
    foreach ($name in 'blue', 'green') {
        $g = $Content.session_hosts[$name]
        $ordered.session_hosts[$name] = [ordered]@{ image_version = $g.image_version; count = [int]$g.count }
    }
    ($ordered | ConvertTo-Json -Depth 5) + "`n" | Set-Content $Path -NoNewline
}

function New-RolloutContent {
    # Puts a new image version on the idle generation and makes it the active one.
    param([Parameter(Mandatory)] $Current, [Parameter(Mandatory)] [string] $ImageVersion, [int] $Count = 0)

    $active = $Current.active_generation
    $idle = if ($active -eq 'blue') { 'green' } else { 'blue' }
    if ($Current.session_hosts[$active].image_version -eq $ImageVersion) { throw "Image version $ImageVersion is already active." }
    if ([int]$Current.session_hosts[$idle].count -gt 0) {
        throw "The previous rollout is not finished: '$idle' still has hosts. Let the retire workflow remove them first."
    }
    if ($Count -le 0) { $Count = [int]$Current.session_hosts[$active].count }

    @{
        active_generation = $idle
        session_hosts     = @{
            $active = $Current.session_hosts[$active]
            $idle   = @{ image_version = $ImageVersion; count = $Count }
        }
    }
}

#endregion
#region Azure and Graph calls

function Update-AzLogin {
    # GitHub's sign-in to Azure lasts about an hour. A rollout can take longer, so sign in again in time.
    param([switch] $Force)
    if (-not $env:ACTIONS_ID_TOKEN_REQUEST_URL -or -not $env:AZURE_CLIENT_ID) { return }
    if (-not $Force -and ((Get-Date) - $script:LastLogin).TotalMinutes -lt 40) { return }

    $uri = "$($env:ACTIONS_ID_TOKEN_REQUEST_URL)&audience=api://AzureADTokenExchange"
    $token = (Invoke-RestMethod -Uri $uri -Headers @{ Authorization = "bearer $env:ACTIONS_ID_TOKEN_REQUEST_TOKEN" }).value
    $null = & az login --service-principal --username $env:AZURE_CLIENT_ID --tenant $env:AZURE_TENANT_ID `
        --federated-token $token --allow-no-subscriptions --output none 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Signing in to Azure again failed.' }
    if ($env:AZURE_SUBSCRIPTION_ID) { & az account set --subscription $env:AZURE_SUBSCRIPTION_ID }
    $script:LastLogin = Get-Date
}

function Invoke-Az {
    # Runs one Azure CLI command and returns its output as text. Retries throttling and server errors.
    param([Parameter(Mandatory)] [string[]] $Arguments, [int] $Attempts = 4)
    Update-AzLogin
    for ($attempt = 1; ; $attempt++) {
        $errorFile = New-TemporaryFile
        try {
            $output = & az @Arguments 2>$errorFile
            $code = $LASTEXITCODE
            $message = Get-Content $errorFile -Raw
        }
        finally { Remove-Item $errorFile -Force }
        if ($code -eq 0) { return ($output -join "`n") }
        $transient = $message -match 'TooManyRequests|\b429\b|\b50[0234]\b|timed out|Connection (reset|aborted)|Conflict: another operation'
        if (-not $transient -or $attempt -ge $Attempts) { throw "az $($Arguments[0..1] -join ' ') failed: $(Hide-PrivateText $message)" }
        Start-Sleep -Seconds ([math]::Pow(2, $attempt) * 5)
    }
}

function Invoke-Rest {
    param(
        [ValidateSet('GET', 'POST', 'PATCH', 'PUT', 'DELETE')] [string] $Method = 'GET',
        [Parameter(Mandatory)] [string] $Uri,
        $Body,
        [string] $Resource
    )
    $arguments = @('rest', '--method', $Method.ToLower(), '--uri', $Uri, '--only-show-errors')
    if ($Resource) { $arguments += '--resource', $Resource }
    $bodyFile = $null
    try {
        if ($null -ne $Body) {
            $bodyFile = New-TemporaryFile
            $Body | ConvertTo-Json -Depth 10 | Set-Content $bodyFile
            $arguments += '--body', "@$bodyFile", '--headers', 'Content-Type=application/json'
        }
        $text = Invoke-Az $arguments
    }
    finally { if ($bodyFile) { Remove-Item $bodyFile -Force } }
    if ($text) { $text | ConvertFrom-Json }
}

function Invoke-RestList {
    # Follows nextLink until every page has been read.
    param([Parameter(Mandatory)] [string] $Uri, [string] $Resource)
    while ($Uri) {
        $page = Invoke-Rest -Uri $Uri -Resource $Resource
        $page.value
        $next = $page.PSObject.Properties['nextLink'] ?? $page.PSObject.Properties['@odata.nextLink']
        $Uri = if ($next) { $next.Value } else { $null }
    }
}

function Get-SubscriptionId {
    if (-not $script:SubscriptionId) {
        $script:SubscriptionId = (Invoke-Az @('account', 'show', '--query', 'id', '--output', 'tsv')).Trim()
    }
    $script:SubscriptionId
}

function Get-HostPoolPath {
    param($Settings)
    "/subscriptions/$(Get-SubscriptionId)/resourceGroups/$($Settings.CoreGroup)/providers/Microsoft.DesktopVirtualization/hostPools/$($Settings.HostPool)"
}

#endregion
#region Hosts

function Get-SessionHosts {
    # Joins the VMs that Terraform created with their records in the AVD host pool.
    param([Parameter(Mandatory)] $Settings)

    $group = "/subscriptions/$(Get-SubscriptionId)/resourceGroups/$($Settings.HostsGroup)"
    $vms = @(Invoke-RestList "https://management.azure.com$group/providers/Microsoft.Compute/virtualMachines?api-version=$script:ComputeApi")
    $records = @(Invoke-RestList "https://management.azure.com$(Get-HostPoolPath $Settings)/sessionHosts?api-version=$script:AvdApi")

    foreach ($vm in $vms | Where-Object { $_ }) {
        $record = $records | Where-Object { $_ -and ($_.name -split '/')[-1].Split('.')[0] -eq $vm.name } | Select-Object -First 1
        $tags = @{}
        if ($vm.PSObject.Properties['tags'] -and $vm.tags) { $vm.tags.PSObject.Properties | ForEach-Object { $tags[$_.Name] = $_.Value } }
        # An existing resource group can hold machines that are not ours.
        if ($tags[$script:HostPoolTag] -ne $Settings.HostPool) { continue }
        [pscustomobject]@{
            Name            = $vm.name
            VmId            = $vm.id
            CreatedAt       = $vm.properties.timeCreated
            Generation      = $tags[$script:GenerationTag]
            State           = if ($tags[$script:ExclusionTag]) { $tags[$script:ExclusionTag] } else { 'open' }
            ImageVersion    = $tags['avd-image-version']
            Tags            = $tags
            Registered      = [bool]$record
            RecordName      = if ($record) { ($record.name -split '/')[-1] } else { $null }
            Status          = if ($record) { $record.properties.status } else { 'NotRegistered' }
            AllowNewSession = if ($record) { [bool]$record.properties.allowNewSession } else { $false }
            Sessions        = if ($record) { [int]$record.properties.sessions } else { 0 }
            HealthChecks    = if ($record) { @($record.properties.sessionHostHealthCheckResults) } else { @() }
        }
    }
}

function Set-VmTags {
    param([Parameter(Mandatory)] [string] $VmId, [hashtable] $Set = @{}, [string[]] $Remove = @())
    $uri = "https://management.azure.com$VmId/providers/Microsoft.Resources/tags/default?api-version=2021-04-01"
    if ($Set.Count) { $null = Invoke-Rest -Method PATCH -Uri $uri -Body @{ operation = 'Merge'; properties = @{ tags = $Set } } }
    if ($Remove.Count) {
        $current = (Invoke-Rest -Uri $uri).properties.tags
        $gone = @{}
        foreach ($name in $Remove) { if ($current.PSObject.Properties[$name]) { $gone[$name] = $current.$name } }
        if ($gone.Count) { $null = Invoke-Rest -Method PATCH -Uri $uri -Body @{ operation = 'Delete'; properties = @{ tags = $gone } } }
    }
}

function Set-AllowNewSession {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] [string] $RecordName, [Parameter(Mandatory)] [bool] $Allow)
    $uri = "https://management.azure.com$(Get-HostPoolPath $Settings)/sessionHosts/${RecordName}?api-version=$script:AvdApi"
    $null = Invoke-Rest -Method PATCH -Uri $uri -Body @{ properties = @{ allowNewSession = $Allow } }
}

function Close-SessionHost {
    # The tag goes on first: without it, autoscale can switch drain mode off again.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost, [Parameter(Mandatory)] [string] $State)
    $tags = @{ $script:ExclusionTag = $State }
    if ($State -eq 'draining' -and -not $SessionHost.Tags['avd-drained-at']) { $tags['avd-drained-at'] = ConvertTo-TagTime (Get-Date) }
    Set-VmTags -VmId $SessionHost.VmId -Set $tags
    if ($SessionHost.Registered) { Set-AllowNewSession $Settings $SessionHost.RecordName $false }
}

function Open-SessionHost {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    Set-AllowNewSession $Settings $SessionHost.RecordName $true
    Set-VmTags -VmId $SessionHost.VmId -Remove @($script:ExclusionTag, 'avd-drained-at', 'avd-emptied-at', 'avd-warned-at')
}

function Get-UserSessions {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    if (-not $SessionHost.Registered) { return }
    Invoke-RestList "https://management.azure.com$(Get-HostPoolPath $Settings)/sessionHosts/$($SessionHost.RecordName)/userSessions?api-version=$script:AvdApi" |
        Where-Object { $_ } | ForEach-Object {
            [pscustomobject]@{ Id = ($_.name -split '/')[-1]; State = $_.properties.sessionState; Path = $_.id }
        }
}

function Send-SessionMessage {
    param([Parameter(Mandatory)] $Session, [Parameter(Mandatory)] [string] $Title, [Parameter(Mandatory)] [string] $Body)
    $uri = "https://management.azure.com$($Session.Path)/sendMessage?api-version=$script:AvdApi"
    $null = Invoke-Rest -Method POST -Uri $uri -Body @{ messageTitle = $Title; messageBody = $Body }
}

function Remove-UserSession {
    param([Parameter(Mandatory)] $Session)
    $null = Invoke-Rest -Method DELETE -Uri "https://management.azure.com$($Session.Path)?api-version=$script:AvdApi&force=true"
}

function New-RegistrationToken {
    # Valid for 4 hours. Only hosts created in this run use it.
    param([Parameter(Mandatory)] $Settings)
    $uri = "https://management.azure.com$(Get-HostPoolPath $Settings)"
    $expires = (Get-Date).ToUniversalTime().AddHours(4).ToString('yyyy-MM-ddTHH:mm:ss.fffffffZ')
    $null = Invoke-Rest -Method PATCH -Uri "${uri}?api-version=$script:AvdApi" -Body @{
        properties = @{ registrationInfo = @{ expirationTime = $expires; registrationTokenOperation = 'Update' } }
    }
    $token = (Invoke-Rest -Method POST -Uri "$uri/retrieveRegistrationToken?api-version=$script:AvdApi").token
    if (-not $token) { throw 'AVD did not return a registration token.' }
    if ($env:GITHUB_ACTIONS) { Write-Host "::add-mask::$token" }
    $token
}

function Invoke-GuestScript {
    param([Parameter(Mandatory)] [string] $VmId, [Parameter(Mandatory)] [string] $ScriptName, [string[]] $Parameters = @())
    $file = if ([IO.Path]::IsPathRooted($ScriptName)) { $ScriptName } else { Join-Path $script:RepoRoot "scripts/guest/$ScriptName" }
    $arguments = @('vm', 'run-command', 'invoke', '--ids', $VmId, '--command-id', 'RunPowerShellScript', '--scripts', "@$file", '--output', 'json')
    if ($Parameters.Count) { $arguments += @('--parameters') + $Parameters }
    $result = Invoke-Az $arguments | ConvertFrom-Json
    $problem = @($result.value | Where-Object { $_.code -like '*StdErr*' } | ForEach-Object { $_.message }) -join ' '
    $output = @($result.value | Where-Object { $_.code -like '*StdOut*' } | ForEach-Object { $_.message }) -join "`n"
    [pscustomobject]@{ Output = $output; Error = $problem }
}

function Remove-HostRecords {
    # Deletes the AVD, Entra ID and Intune records of hosts that Terraform is about to delete.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)

    if ($SessionHost.Registered) {
        $uri = "https://management.azure.com$(Get-HostPoolPath $Settings)/sessionHosts/$($SessionHost.RecordName)?api-version=$script:AvdApi"
        $null = Invoke-Rest -Method DELETE -Uri $uri
    }
    # The directory clean-up needs the Graph permissions that come with the Intune feature.
    if (-not $Settings.Features.intune) { return }
    $graph = 'https://graph.microsoft.com'
    $filter = [uri]::EscapeDataString("deviceName eq '$($SessionHost.Name)'")
    foreach ($device in Invoke-RestList "$graph/v1.0/deviceManagement/managedDevices?`$filter=$filter" -Resource $graph) {
        if ($device) { $null = Invoke-Rest -Method DELETE -Uri "$graph/v1.0/deviceManagement/managedDevices/$($device.id)" -Resource $graph }
    }
    $filter = [uri]::EscapeDataString("displayName eq '$($SessionHost.Name)'")
    foreach ($device in Invoke-RestList "$graph/v1.0/devices?`$filter=$filter" -Resource $graph) {
        if ($device) { $null = Invoke-Rest -Method DELETE -Uri "$graph/v1.0/devices/$($device.id)" -Resource $graph }
    }
}

function Start-DeletedHosts {
    # Azure refuses to delete the run command and extensions of a stopped VM, and Terraform deletes those before the VM.
    # Call this after Remove-HostRecords: without a record, a host that runs again cannot receive users.
    param([object[]] $SessionHosts = @())
    if (-not $SessionHosts) { return }
    Write-Host "Starting $($SessionHosts.Name -join ', ') so that Azure can delete them."
    $null = Invoke-Az (@('vm', 'start', '--ids') + @($SessionHosts.VmId))
}

#endregion
#region Validation

function New-Check {
    param([string] $Name, [bool] $Ok, [string] $Detail = '')
    [pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail }
}

function Get-MinimumBuild {
    # The Windows build a host must have, taken from the image version it was made from.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] [string] $ImageVersion)
    if ($Settings.Image.source -eq 'marketplace') { return ($ImageVersion -split '\.')[0..1] -join '.' }

    $gallery = $Settings.Gallery
    $subscription = if ($gallery.subscription_id) { $gallery.subscription_id } else { Get-SubscriptionId }
    $path = "/subscriptions/$subscription/resourceGroups/$($gallery.resource_group)/providers/Microsoft.Compute" +
        "/galleries/$($gallery.name)/images/$($gallery.definition)/versions/$ImageVersion"
    $tags = (Invoke-Rest -Uri "https://management.azure.com${path}?api-version=2023-07-03").tags
    if (-not $tags -or -not $tags.os_build) { throw "Image version $ImageVersion has no os_build tag. Was it made by the image workflow?" }
    $tags.os_build
}

function Test-Extensions {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    $expected = @()
    if ($Settings.Features.entra_join) { $expected += 'AADLoginForWindows' }
    if ($Settings.Features.monitoring) { $expected += 'AzureMonitorWindowsAgent' }
    $found = @(Invoke-RestList "https://management.azure.com$($SessionHost.VmId)/extensions?api-version=$script:ComputeApi" | Where-Object { $_ })
    foreach ($name in $expected) {
        $extension = $found | Where-Object name -EQ $name
        $state = if ($extension) { $extension.properties.provisioningState } else { 'missing' }
        New-Check "Extension: $name" ($state -eq 'Succeeded') $(if ($state -ne 'Succeeded') { "State is $state." })
    }
    foreach ($extension in $found | Where-Object { $_.name -notin $expected -and $_.properties.provisioningState -ne 'Succeeded' }) {
        New-Check "Extension: $($extension.name)" $false "State is $($extension.properties.provisioningState)."
    }
}

function Test-AvdHealth {
    # AVD reports a host that is not joined as Unavailable. With -NotJoined, only failures that come from that are accepted.
    param([Parameter(Mandatory)] $SessionHost, [switch] $NotJoined)
    $failed = @($SessionHost.HealthChecks | Where-Object { $_ -and $_.healthCheckResult -eq 'HealthCheckFailed' } |
            ForEach-Object { $_.healthCheckName })
    $joinChecks = 'DomainJoinedCheck', 'DomainTrustCheck', 'DomainReachable', 'AADJoinedHealthCheck'
    $other = @($failed | Where-Object { $_ -notin $joinChecks })
    # Without a failed join check, or in a state such as Shutdown or Upgrading, the missing join is not the reason.
    $ok = if ($NotJoined -and $failed.Count -gt 0) { $SessionHost.Status -in 'Available', 'Unavailable' -and $other.Count -eq 0 }
    else { $SessionHost.Status -eq 'Available' -and $failed.Count -eq 0 }
    New-Check 'AVD health' $ok $(if (-not $ok) { "Status is $($SessionHost.Status). Failed checks: $(if ($failed) { $failed -join ', ' } else { 'none' })." })
}

function ConvertFrom-GuestOutput {
    param([string] $Output, [string] $ErrorText)
    if ($Output -notmatch 'AVDRESULT:(\[.*\])') { return New-Check 'Checks on the host' $false "The check script returned no result. $ErrorText" }
    foreach ($item in $Matches[1] | ConvertFrom-Json) { New-Check $item.n $item.ok $item.d }
}

function Test-Guest {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost, [Parameter(Mandatory)] [string] $MinimumBuild)
    $config = @{ minimumBuild = $MinimumBuild; features = $Settings.Features; applications = @($Settings.Validation.applications) }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($config | ConvertTo-Json -Depth 5 -Compress)))
    $result = Invoke-GuestScript $SessionHost.VmId 'Test-SessionHostGuest.ps1' @("Config=$encoded")
    ConvertFrom-GuestOutput $result.Output $result.Error
}

function Get-ValidationScripts {
    # The customer's own checks from validation.scripts, for one place: "host" or "runner".
    param([Parameter(Mandatory)] $Settings, [ValidateSet('host', 'runner')] [string] $RunOn)
    foreach ($item in @($Settings.Validation.scripts | Where-Object { $_ -and (-not $RunOn -or $_.run_on -eq $RunOn) })) {
        $path = Join-Path $script:RepoRoot "validation/$($item.file)"
        if (-not (Test-Path $path -PathType Leaf)) { throw "The validation script '$($item.name)' names validation/$($item.file), which does not exist." }
        [pscustomobject]@{ Name = $item.name; Path = $path; RunOn = $item.run_on; TimeoutSeconds = [int]([double]$item.timeout_minutes * 60); Settings = $item.settings }
    }
}

function Get-ScriptVariables {
    # What a custom script finds in its environment variables.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost, [Parameter(Mandatory)] $Script)
    $variables = @{
        AVD_ENVIRONMENT    = $Settings.Environment
        AVD_HOST_NAME      = $SessionHost.Name
        AVD_HOST_POOL      = $Settings.HostPool
        AVD_RESOURCE_GROUP = $Settings.HostsGroup
        AVD_IMAGE_VERSION  = "$($SessionHost.ImageVersion)"
    }
    foreach ($key in @($Script.Settings.Keys)) { $variables[$key] = "$($Script.Settings[$key])" }
    $variables
}

function Test-HostScripts {
    # Runs the customer's scripts on a host, in one run command because each of those takes about half a minute.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    $scripts = @(Get-ValidationScripts $Settings 'host')
    if (-not $scripts) { return }
    $jobs = @($scripts | ForEach-Object {
            @{ name = $_.Name; seconds = $_.TimeoutSeconds; variables = Get-ScriptVariables $Settings $SessionHost $_
                content = [Convert]::ToBase64String([IO.File]::ReadAllBytes($_.Path)) }
        })
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $jobs -Depth 5 -Compress)))

    # The scripts travel inside the file, because the parameters of a run command are limited in length.
    $file = Join-Path ([IO.Path]::GetTempPath()) "avd-scripts-$([guid]::NewGuid()).ps1"
    try {
        (Get-Content (Join-Path $script:RepoRoot 'scripts/guest/Invoke-ValidationScripts.ps1') -Raw).Replace('__JOBS__', $encoded) | Set-Content $file
        $result = Invoke-GuestScript $SessionHost.VmId $file
    }
    finally { Remove-Item $file -Force -ErrorAction SilentlyContinue }
    $checks = @(ConvertFrom-GuestOutput $result.Output $result.Error)
    $checks
    if ($checks.Count -eq $scripts.Count) { return }
    New-Check 'Validation scripts' $false "Results came back for $($checks.Count) of $($scripts.Count) scripts."
}

function Test-RunnerScripts {
    # Runs the customer's scripts here, once for each host, with the pipeline's sign-in to Azure.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    foreach ($item in Get-ValidationScripts $Settings 'runner') {
        Update-AzLogin
        $start = [Diagnostics.ProcessStartInfo]::new($(if ($item.Path -like '*.sh') { 'bash' } else { 'pwsh' }))
        if ($item.Path -like '*.sh') { $start.ArgumentList.Add($item.Path) }
        else {
            # Turns an error into a message on one line. The host does the same.
            $command = "try { & '$($item.Path -replace "'", "''")'; if (`$?) { exit 0 }; exit [math]::Max(1, `$LASTEXITCODE) } catch { `$_.Exception.Message; exit 1 }"
            '-NoProfile', '-NonInteractive', '-Command', $command | ForEach-Object { $start.ArgumentList.Add($_) }
        }
        $start.WorkingDirectory = $script:RepoRoot
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $variables = Get-ScriptVariables $Settings $SessionHost $item
        foreach ($key in $variables.Keys) { $start.Environment[$key] = $variables[$key] }

        $process = [Diagnostics.Process]::Start($start)
        $output = $process.StandardOutput.ReadToEndAsync()
        $problem = $process.StandardError.ReadToEndAsync()
        $finished = $process.WaitForExit($item.TimeoutSeconds * 1000)
        if (-not $finished) { $process.Kill($true); $process.WaitForExit() }
        # Something that the script left running in the background can keep the output open.
        $null = [Threading.Tasks.Task]::WaitAll(@($output, $problem), 5000)
        # Normal output comes last, because its last line is the message.
        $lines = @(@($problem, $output) | Where-Object IsCompleted | ForEach-Object { $_.Result -split "`r?`n" } | Where-Object { $_.Trim() })
        $lines | ForEach-Object { Write-Host "  $($item.Name): $(Hide-PrivateText $_)" }

        $detail = if (-not $finished) { "It did not finish in $($item.TimeoutSeconds) seconds." }
        elseif ($process.ExitCode -ne 0) { "$(if ($lines) { $lines[-1].Trim() } else { 'It wrote no message.' }) (exit code $($process.ExitCode))" }
        else { "$(if ($lines) { $lines[-1].Trim() })" }
        if ($detail.Length -gt 300) { $detail = $detail.Substring(0, 300) }
        New-Check "Script: $($item.Name)" ($finished -and $process.ExitCode -eq 0) $detail
    }
}

function Test-PolicyReport {
    # Turns Intune's per-device policy report into checks. Anything that is not clearly good counts as not passed.
    param($Report, [string[]] $RequiredPolicies = @())
    $columns = @($Report.Schema | ForEach-Object { $_.Column })
    $nameAt = $columns.IndexOf('PolicyName')
    $stateAt = $columns.IndexOf('PolicyStatus_loc')
    if ($nameAt -lt 0 -or $stateAt -lt 0) { return New-Check 'Intune policies' $false 'Intune returned a report in an unexpected format.' }

    $states = @{}
    foreach ($row in $Report.Values) { $states["$($row[$nameAt])"] = "$($row[$stateAt])" }
    $bad = @($states.GetEnumerator() | Where-Object { $_.Value -notin 'Succeeded', 'Success', 'Compliant', 'Not applicable' } |
            ForEach-Object { "$($_.Key): $($_.Value)" })
    $missing = @($RequiredPolicies | Where-Object { $_ -notin $states.Keys -or $states[$_] -eq 'Not applicable' } | ForEach-Object { "${_}: not applied" })
    $problems = $bad + $missing
    New-Check 'Intune policies' ($problems.Count -eq 0) ($problems -join '; ')
}

function Test-Intune {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    $graph = 'https://graph.microsoft.com'
    $filter = [uri]::EscapeDataString("deviceName eq '$($SessionHost.Name)'")
    $device = @(Invoke-RestList "$graph/v1.0/deviceManagement/managedDevices?`$filter=$filter" -Resource $graph | Where-Object { $_ }) |
        Sort-Object { [datetime]$_.enrolledDateTime } -Descending | Select-Object -First 1
    if (-not $device) { return New-Check 'Intune device' $false 'Intune does not know this host yet.' }

    $synced = [datetime]$device.lastSyncDateTime -gt [datetime]$SessionHost.CreatedAt
    New-Check 'Intune check-in' $synced $(if (-not $synced) { 'The host has not checked in since it was built.' })
    New-Check 'Intune compliance' ($device.complianceState -eq 'compliant') $(if ($device.complianceState -ne 'compliant') { "State is $($device.complianceState)." })

    $types = 'Microsoft.Management.Services.Api.DeviceConfiguration', 'DeviceManagementConfigurationPolicy',
        'DeviceConfigurationAdmxPolicy', 'Microsoft.Management.Services.Api.DeviceManagementIntent'
    $typeFilter = ($types | ForEach-Object { "(PolicyBaseTypeName eq '$_')" }) -join ' or '
    $report = Invoke-Rest -Method POST -Uri "$graph/beta/deviceManagement/reports/getConfigurationPoliciesReportForDevice" -Resource $graph -Body @{
        select = @('PolicyName', 'PolicyStatus')
        filter = "($typeFilter) and (IntuneDeviceId eq '$($device.id)')"
        skip   = 0
        top    = 200
    }
    Test-PolicyReport $report $Settings.Validation.required_policies
}

function Test-Logs {
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost)
    $result = Invoke-Rest -Method POST -Uri "https://api.loganalytics.io/v1$($Settings.LogAnalyticsId)/query" -Resource 'https://api.loganalytics.io' -Body @{
        query = "Heartbeat | where TimeGenerated > ago(20m) and _ResourceId =~ '$($SessionHost.VmId)' | count"
    }
    $count = [int]$result.tables[0].rows[0][0]
    New-Check 'Logs arriving' ($count -gt 0) $(if ($count -eq 0) { 'No heartbeat in Log Analytics in the last 20 minutes.' })
}

function Test-SessionHost {
    # Every check for one host. An unexpected error counts as a failed check, never as a pass.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] $SessionHost, [Parameter(Mandatory)] [string] $MinimumBuild)

    $tests = [ordered]@{
        'VM extensions'      = { Test-Extensions $Settings $SessionHost }
        'AVD health'         = { Test-AvdHealth $SessionHost -NotJoined:(-not $Settings.Features.entra_join) }
        'Checks on the host' = { Test-Guest $Settings $SessionHost $MinimumBuild }
    }
    if ($Settings.Features.intune) { $tests['Intune'] = { Test-Intune $Settings $SessionHost } }
    if ($Settings.Features.monitoring) { $tests['Logs arriving'] = { Test-Logs $Settings $SessionHost } }

    $results = @(foreach ($name in $tests.Keys) {
            try { & $tests[$name] }
            catch { New-Check $name $false $_.Exception.Message }
        })
    $results
    # The customer's own scripts run on a host that is otherwise ready, so they do not have to wait for anything.
    if ($results | Where-Object { -not $_.Ok }) { return }
    foreach ($place in 'Test-HostScripts', 'Test-RunnerScripts') {
        try { & $place $Settings $SessionHost }
        catch { New-Check 'Validation scripts' $false $_.Exception.Message }
    }
}

#endregion
#region Decisions

function Get-UnsafeChanges {
    # Reads a Terraform plan and lists the changes that could interrupt users.
    # A host may be changed or deleted only when it is closed to new sessions and has no sessions left.
    param([Parameter(Mandatory)] $Plan, [object[]] $SessionHosts = @(), [switch] $AllowDestroy)

    # Verified modules create some of these through azapi, where the Azure type is an attribute of the resource.
    $protected = 'azurerm_virtual_desktop_host_pool', 'azurerm_virtual_desktop_application_group', 'azurerm_virtual_desktop_workspace',
        'azurerm_shared_image', 'azurerm_shared_image_gallery', 'azurerm_resource_group',
        'Microsoft.Storage/storageAccounts', 'Microsoft.Storage/storageAccounts/fileServices/shares',
        'Microsoft.Network/virtualNetworks', 'Microsoft.Network/virtualNetworks/subnets', 'Microsoft.KeyVault/vaults'

    foreach ($change in @($Plan.resource_changes | Where-Object { $_ })) {
        $actions = @($change.change.actions)
        $type = if ($change.type -eq 'azapi_resource') { "$($change.change.before.type)".Split('@')[0] } else { $change.type }

        if ($change.type -eq 'azurerm_virtual_desktop_scaling_plan' -and @($change.change.after.schedule).ramp_down_force_logoff_users -contains $true) {
            "$($change.address): autoscale must never sign users out."
        }
        if (-not ($actions -contains 'delete' -or $actions -contains 'update')) { continue }

        # Roles on a host can change at any time. They do not touch the machine.
        if ($change.address -match '^module\.host\["[^"]+"\]\.module\.login\[') { continue }
        if ($change.address -match '^module\.host\["(?<name>[^"]+)"\]') {
            $name = $Matches.name
            $target = $SessionHosts | Where-Object Name -EQ $name
            if (-not $target) { continue }
            if ($target.State -eq 'open' -or $target.AllowNewSession) { "$($change.address): $name is open to users." }
            elseif ($target.Sessions -gt 0) { "$($change.address): $name still has $($target.Sessions) session(s)." }
        }
        elseif ($actions -contains 'delete' -and $type -in $protected -and -not $AllowDestroy) {
            "$($change.address): this resource is protected and must not be deleted or replaced."
        }
    }
}

function Get-PlanChanges {
    # One line per change that a plan would make.
    param([Parameter(Mandatory)] $Plan)
    foreach ($change in @($Plan.resource_changes | Where-Object { $_ })) {
        $actions = @($change.change.actions) -join '+'
        if ($actions -in 'no-op', 'read') { continue }
        # The verified host pool module makes a registration token that expires, so every later plan wants a new one.
        # The rollout makes its own token, so this is not a change worth an approval.
        if ($change.type -eq 'azurerm_virtual_desktop_host_pool_registration_info') { continue }
        "$actions $($change.address)"
    }
}

function Get-ChangesDigest {
    # A short fingerprint of a list of changes. It shows whether a plan is still the one that was approved.
    param([string[]] $Changes = @())
    $text = (@($Changes | Where-Object { $_ } | Sort-Object -CaseSensitive) -join "`n")
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text))).ToLower().Substring(0, 16)
}

function Assert-ApprovedChanges {
    # Stops when a plan differs from the approved one. An empty plan is fine: the work was already done.
    param([string[]] $Changes = @(), [string] $Approved)
    if (-not $Approved -or $Approved -eq 'unknown' -or -not @($Changes | Where-Object { $_ })) { return }
    if ((Get-ChangesDigest $Changes) -ne $Approved) {
        throw "Azure has changed since this was planned, so the plan is different now. Nothing was changed. Run the pipeline again.`n$($Changes -join "`n")"
    }
}

function Test-RolloutComplete {
    # True when every wanted host is open and no other host still takes users.
    param([Parameter(Mandatory)] $Rollout, [object[]] $SessionHosts = @())
    $active = $Rollout.active_generation
    $open = @($SessionHosts | Where-Object { $_.Generation -eq $active -and $_.State -eq 'open' })
    $unfinished = @($SessionHosts | Where-Object { $_.State -eq 'validating' -or ($_.Generation -ne $active -and $_.State -eq 'open') -or
            ($_.Generation -eq $active -and $_.State -ne 'open') })
    $open.Count -eq [int]$Rollout.session_hosts[$active].count -and $unfinished.Count -eq 0
}

function Get-DeletedHosts {
    param([Parameter(Mandatory)] $Plan)
    foreach ($change in @($Plan.resource_changes | Where-Object { $_ })) {
        if ($change.type -eq 'azurerm_windows_virtual_machine' -and @($change.change.actions) -contains 'delete' -and
            $change.address -match '^module\.host\["(?<name>[^"]+)"\]') { $Matches.name }
    }
}

function Get-RetireAction {
    # Decides what to do with one draining host. Never returns a sign-out.
    param([Parameter(Mandatory)] $SessionHost, [Parameter(Mandatory)] $Rollout, [datetime] $Now = (Get-Date).ToUniversalTime())

    if ($SessionHost.State -eq 'retired') { return 'none' }
    if ($SessionHost.State -ne 'draining') { return 'none' }
    if ($SessionHost.AllowNewSession) { return 'close' }
    if ($SessionHost.Sessions -eq 0) { return 'stop' }

    $drainedAt = ConvertTo-Utc $SessionHost.Tags['avd-drained-at']
    if ($drainedAt -and ($Now - $drainedAt).TotalHours -ge $Rollout.active_session_limit_hours) { return 'needs-approval' }
    $warnedAt = ConvertTo-Utc $SessionHost.Tags['avd-warned-at']
    if (-not $warnedAt -or ($Now - $warnedAt).TotalHours -ge $Rollout.warn_every_hours) { return 'warn' }
    'wait'
}

function Test-GenerationRemovable {
    # True when every host of the generation has been stopped for longer than the rollback window.
    param([object[]] $SessionHosts, [Parameter(Mandatory)] [int] $WindowHours, [datetime] $Now = (Get-Date).ToUniversalTime())
    if (-not $SessionHosts) { return $false }
    foreach ($item in $SessionHosts) {
        $emptiedAt = ConvertTo-Utc $item.Tags['avd-emptied-at']
        if ($item.State -ne 'retired' -or -not $emptiedAt -or ($Now - $emptiedAt).TotalHours -lt $WindowHours) { return $false }
    }
    $true
}

# Times are stored in tags as Unix seconds. PowerShell would turn an ISO date in JSON into a local date object.
function ConvertTo-Utc {
    param([string] $Value)
    if (-not $Value) { return $null }
    [datetimeoffset]::FromUnixTimeSeconds([long]$Value).UtcDateTime
}

function ConvertTo-TagTime {
    param([Parameter(Mandatory)] [datetime] $Time)
    "$([datetimeoffset]::new($Time.ToUniversalTime()).ToUnixTimeSeconds())"
}

#endregion
#region Terraform

function Invoke-Terraform {
    param([Parameter(Mandatory)] [string] $Stack, [Parameter(Mandatory)] [string[]] $Arguments)
    & terraform "-chdir=$(Join-Path $script:RepoRoot "terraform/$Stack")" @Arguments 2>&1 | ForEach-Object { Hide-PrivateText "$_" } | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "terraform $($Arguments[0]) failed for $Stack." }
}

function Initialize-Stack {
    # Connects a stack to its state file.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] [string] $Stack)
    Invoke-Terraform $Stack @('init', '-input=false', '-lockfile=readonly', '-reconfigure',
        "-backend-config=subscription_id=$($Settings.Azure.subscription_id)",
        "-backend-config=resource_group_name=$($Settings.State.resource_group)",
        "-backend-config=storage_account_name=$($Settings.State.storage_account)",
        "-backend-config=container_name=$($Settings.State.container)",
        "-backend-config=key=$Stack.tfstate")
}

function New-Plan {
    # Plans one stack and returns the plan as an object. The caller deletes the file, because a plan holds secrets.
    param([Parameter(Mandatory)] $Settings, [Parameter(Mandatory)] [string] $Stack, [Parameter(Mandatory)] [string] $File, [string[]] $Extra = @())
    Invoke-Terraform $Stack (@('plan', '-input=false', "-out=$File") + @(Get-VarFileArguments $Settings.Environment) + $Extra)
    $json = & terraform "-chdir=$(Join-Path $script:RepoRoot "terraform/$Stack")" show -json $File
    if ($LASTEXITCODE -ne 0) { throw "terraform show failed for $Stack." }
    $json | ConvertFrom-Json -Depth 100
}

#endregion
#region Output

function Set-WorkflowOutput {
    # Passes a value to later steps and jobs of a workflow.
    param([Parameter(Mandatory)] [string] $Name, [Parameter(Mandatory)] [AllowEmptyString()] [string] $Value)
    if ($env:GITHUB_OUTPUT) { "$Name=$Value" | Add-Content $env:GITHUB_OUTPUT }
}

function Write-Summary {
    param([Parameter(Mandatory)] [AllowEmptyString()] [string] $Text)
    $Text = Hide-PrivateText $Text
    Write-Host $Text
    if ($env:GITHUB_STEP_SUMMARY) { $Text | Add-Content $env:GITHUB_STEP_SUMMARY }
}

#endregion

Export-ModuleMember -Function *
