BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '../scripts/AvdOps.psm1') -Force

    function New-TestHost {
        param([string] $Name = 'h1', [string] $State = 'draining', [int] $Sessions = 0, [bool] $Allow = $false, [hashtable] $Tags = @{})
        [pscustomobject]@{ Name = $Name; State = $State; Sessions = $Sessions; AllowNewSession = $Allow; Tags = $Tags; Status = 'Available'; HealthChecks = @() }
    }
    function New-TestPlan {
        param([string] $Address, [string] $Type, [string[]] $Actions, $Before, $After)
        [pscustomobject]@{ resource_changes = @([pscustomobject]@{ address = $Address; type = $Type; change = [pscustomobject]@{ actions = $Actions; before = $Before; after = $After } }) }
    }
}

Describe 'Plan safety' {
    BeforeAll { $address = 'module.host["h1"].azurerm_windows_virtual_machine.host'; $type = 'azurerm_windows_virtual_machine' }

    It 'blocks <actions> on an open host' -ForEach @(@{ actions = @('delete') }, @{ actions = @('update') }, @{ actions = @('delete', 'create') }) {
        Get-UnsafeChanges -Plan (New-TestPlan $address $type $actions) -SessionHosts (New-TestHost -State open -Allow $true) | Should -Match 'open to users'
    }
    It 'blocks deleting a draining host that still has users' {
        Get-UnsafeChanges -Plan (New-TestPlan $address $type delete) -SessionHosts (New-TestHost -Sessions 2) | Should -Match '2 session'
    }
    It 'allows deleting an empty, closed host' {
        Get-UnsafeChanges -Plan (New-TestPlan $address $type delete) -SessionHosts (New-TestHost -State retired) | Should -BeNullOrEmpty
    }
    It 'allows changing who may sign in to an open host' {
        $login = 'module.host["h1"].module.login["Virtual Machine User Login"].azurerm_role_assignment.group["g"]'
        Get-UnsafeChanges -Plan (New-TestPlan $login 'azurerm_role_assignment' delete) -SessionHosts (New-TestHost -State open -Allow $true) | Should -BeNullOrEmpty
    }
    It 'allows creating hosts' {
        Get-UnsafeChanges -Plan (New-TestPlan $address $type create) | Should -BeNullOrEmpty
    }
    It 'protects the host pool and the profiles, unless destroying is allowed' {
        $plan = New-TestPlan 'module.host_pool.module.host_pool.azurerm_virtual_desktop_host_pool.this' 'azurerm_virtual_desktop_host_pool' delete
        Get-UnsafeChanges -Plan $plan | Should -Match 'protected'
        $plan = New-TestPlan 'module.profile_storage[0].module.account.azapi_resource.this' 'azapi_resource' delete -Before ([pscustomobject]@{ type = 'Microsoft.Storage/storageAccounts@2025-06-01' })
        Get-UnsafeChanges -Plan $plan | Should -Match 'protected'
        Get-UnsafeChanges -Plan $plan -AllowDestroy | Should -BeNullOrEmpty
    }
    It 'refuses autoscale that signs users out' {
        $after = [pscustomobject]@{ schedule = @([pscustomobject]@{ ramp_down_force_logoff_users = $true }) }
        Get-UnsafeChanges -Plan (New-TestPlan 'x' 'azurerm_virtual_desktop_scaling_plan' create -After $after) | Should -Match 'never sign users out'
    }
}

Describe 'Comparing a plan with the approved one' {
    It 'ignores the order of changes' { Get-ChangesDigest @('create a', 'delete b') | Should -Be (Get-ChangesDigest @('delete b', 'create a')) }
    It 'accepts the same changes, or none' {
        { Assert-ApprovedChanges @('create a') (Get-ChangesDigest @('create a')) } | Should -Not -Throw
        { Assert-ApprovedChanges @() (Get-ChangesDigest @('create a')) } | Should -Not -Throw
    }
    It 'stops at different changes' { { Assert-ApprovedChanges @('delete a') (Get-ChangesDigest @('create a')) } | Should -Throw '*Nothing was changed*' }
}

Describe 'Looking after old hosts' {
    BeforeAll {
        $rollout = @{ warn_every_hours = 12; active_session_limit_hours = 72 }
        $now = [datetime]::new(2026, 12, 20, 12, 0, 0, [DateTimeKind]::Utc)
    }

    It 'stops an empty host' { Get-RetireAction (New-TestHost) $rollout $now | Should -Be 'stop' }
    It 'never touches an open host' { Get-RetireAction (New-TestHost -State open -Allow $true) $rollout $now | Should -Be 'none' }
    It 'warns first, then waits' {
        Get-RetireAction (New-TestHost -Sessions 1) $rollout $now | Should -Be 'warn'
        Get-RetireAction (New-TestHost -Sessions 1 -Tags @{ 'avd-warned-at' = (ConvertTo-TagTime $now.AddHours(-2)) }) $rollout $now | Should -Be 'wait'
    }
    It 'asks for approval after the limit instead of signing users out' {
        Get-RetireAction (New-TestHost -Sessions 1 -Tags @{ 'avd-drained-at' = (ConvertTo-TagTime $now.AddHours(-73)) }) $rollout $now | Should -Be 'needs-approval'
    }
    It 'keeps hosts until the rollback window has passed' {
        $recent = New-TestHost -State retired -Tags @{ 'avd-emptied-at' = (ConvertTo-TagTime $now.AddHours(-10)) }
        $past = New-TestHost -State retired -Tags @{ 'avd-emptied-at' = (ConvertTo-TagTime $now.AddHours(-49)) }
        Test-GenerationRemovable @($past, $recent) 48 $now | Should -BeFalse
        Test-GenerationRemovable @($past, $past) 48 $now | Should -BeTrue
        Test-GenerationRemovable @() 48 $now | Should -BeFalse
    }
}

Describe 'Choosing the next generation' {
    BeforeAll { $current = @{ active_generation = 'blue'; session_hosts = @{ blue = @{ image_version = '1.0.0'; count = 3 }; green = @{ image_version = ''; count = 0 } } } }

    It 'fills the idle generation and keeps the current one' {
        $next = New-RolloutContent $current '1.1.0'
        $next.active_generation | Should -Be 'green'
        $next.session_hosts.green.count | Should -Be 3
        $next.session_hosts.blue.count | Should -Be 3
    }
    It 'refuses while the previous rollout is unfinished' {
        $busy = @{ active_generation = 'blue'; session_hosts = @{ blue = @{ image_version = '1.0.0'; count = 3 }; green = @{ image_version = '0.9.0'; count = 3 } } }
        { New-RolloutContent $busy '1.1.0' } | Should -Throw '*not finished*'
    }
}

Describe 'Reading check results' {
    It 'treats missing output as a failure' { (ConvertFrom-GuestOutput -Output 'nothing' -ErrorText 'boom').Ok | Should -BeFalse }
    It 'reads the results from a host' {
        $checks = ConvertFrom-GuestOutput -Output 'AVDRESULT:[{"n":"A","ok":true,"d":""},{"n":"B","ok":false,"d":"bad"}]'
        $checks.Count | Should -Be 2
        ($checks | Where-Object { -not $_.Ok }).Name | Should -Be 'B'
    }
    It 'gets results from the real check script' {
        # Stand-ins for the Windows parts. The script itself runs as it does on a host.
        function dsregcmd.exe { 'AzureAdJoined : NO' }
        function Test-NetConnection { $true }
        function Get-MpComputerStatus { [pscustomobject]@{ AntivirusEnabled = $true; RealTimeProtectionEnabled = $true; AntivirusSignatureAge = 463 } }
        function Get-ItemProperty { [pscustomobject]@{ Stage = 'registered'; CurrentBuildNumber = '26200'; UBR = 9725 } }
        $config = @{ minimumBuild = '26200.9725'; features = @{ entra_join = $false }; applications = @(@{ name = 'Gone'; path = '/does/not/exist' }) } | ConvertTo-Json -Depth 5
        $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($config))
        $output = & (Join-Path $PSScriptRoot '../scripts/guest/Test-SessionHostGuest.ps1') -Config $encoded
        $checks = ConvertFrom-GuestOutput -Output $output
        $checks.Count | Should -Be 7
        ($checks | Where-Object { -not $_.Ok }).Name | Should -Be @('Defender', 'App: Gone')
    }
    It 'fails a host when Intune reports <state>' -ForEach @(@{ state = 'Error' }, @{ state = 'Conflict' }, @{ state = 'Pending' }, @{ state = '' }) {
        $report = [pscustomobject]@{ Schema = @(@{ Column = 'PolicyName' }, @{ Column = 'PolicyStatus_loc' }); Values = @(, @('P', $state)) }
        (Test-PolicyReport $report).Ok | Should -BeFalse
    }
    It 'passes good policies and fails when a required one is absent' {
        $report = [pscustomobject]@{ Schema = @(@{ Column = 'PolicyName' }, @{ Column = 'PolicyStatus_loc' }); Values = @(@('P', 'Succeeded'), @('Q', 'Not applicable')) }
        (Test-PolicyReport $report @('P')).Ok | Should -BeTrue
        (Test-PolicyReport $report @('P', 'R')).Detail | Should -Match 'R: not applied'
    }
    It 'fails unhealthy hosts' {
        $item = [pscustomobject]@{ Status = 'NeedsAssistance'; HealthChecks = @([pscustomobject]@{ healthCheckName = 'UrlsAccessibleCheck'; healthCheckResult = 'HealthCheckFailed' }) }
        (Test-AvdHealth $item).Detail | Should -Match 'UrlsAccessibleCheck'
        (Test-AvdHealth $item -NotJoined).Ok | Should -BeFalse
    }
    It 'accepts a host that is not joined only when that is intended and nothing else is wrong' {
        $join = [pscustomobject]@{ healthCheckName = 'DomainJoinedCheck'; healthCheckResult = 'HealthCheckFailed' }
        $other = [pscustomobject]@{ healthCheckName = 'SxSStackListenerCheck'; healthCheckResult = 'HealthCheckFailed' }
        $item = [pscustomobject]@{ Status = 'Unavailable'; HealthChecks = @($join) }
        (Test-AvdHealth $item).Ok | Should -BeFalse
        (Test-AvdHealth $item -NotJoined).Ok | Should -BeTrue
        foreach ($status in 'Shutdown', 'Upgrading', 'NeedsAssistance') {
            $item.Status = $status
            (Test-AvdHealth $item -NotJoined).Ok | Should -BeFalse
        }
        $item.Status = 'Unavailable'
        $item.HealthChecks = @($join, $other)
        (Test-AvdHealth $item -NotJoined).Ok | Should -BeFalse
        $item.HealthChecks = @()
        (Test-AvdHealth $item -NotJoined).Ok | Should -BeFalse
    }
}
