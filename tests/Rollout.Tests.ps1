# Runs the real scripts against a fake Azure and a fake Terraform, through a whole patch cycle.
BeforeAll {
    $repo = Split-Path $PSScriptRoot -Parent
    $savedPath = $env:PATH
    # Git on Windows does not keep the executable flag.
    if (-not $IsWindows) { chmod +x (Join-Path $PSScriptRoot 'fakes/az') (Join-Path $PSScriptRoot 'fakes/terraform') }
    $env:PATH = (Join-Path $PSScriptRoot 'fakes') + [IO.Path]::PathSeparator + $env:PATH

    function Reset-World {
        $env:AVD_CONFIG_ROOT = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item $env:AVD_CONFIG_ROOT -ItemType Directory -Force | Out-Null
        Copy-Item (Join-Path $PSScriptRoot 'fixtures/config/common.tfvars'), (Join-Path $PSScriptRoot 'fixtures/config/small.tfvars') $env:AVD_CONFIG_ROOT
        $script:file = Join-Path $env:AVD_CONFIG_ROOT 'small.hosts.tfvars.json'
        $env:FAKE_STATE = Join-Path $env:AVD_CONFIG_ROOT 'state.json'
        $env:GITHUB_OUTPUT = Join-Path $env:AVD_CONFIG_ROOT 'output.txt'
        @{ vms = @{}; bad = @{}; events = @(); infrastructure = $true } | ConvertTo-Json | Set-Content $env:FAKE_STATE
        Set-Rollout blue '26200.1.1' 2 '' 0
    }
    function Set-Rollout {
        param($Active, $Blue, $BlueCount, $Green, $GreenCount)
        @{ active_generation = $Active; session_hosts = @{ blue = @{ image_version = $Blue; count = $BlueCount }; green = @{ image_version = $Green; count = $GreenCount } } } |
            ConvertTo-Json -Depth 5 | Set-Content $script:file
    }
    function Get-World { Get-Content $env:FAKE_STATE -Raw | ConvertFrom-Json -AsHashtable }
    function Edit-World { param([scriptblock] $Change) $w = Get-World; & $Change $w; $w | ConvertTo-Json -Depth 8 | Set-Content $env:FAKE_STATE }
    function Invoke-Deploy { param([double] $SettleMinutes = 0) & (Join-Path $repo 'scripts/Deploy-SessionHosts.ps1') -Environment small -PollSeconds 1 -SettleMinutes $SettleMinutes -ReportFolder (Join-Path $TestDrive 'reports') *>&1 | Out-Null }
    function Invoke-Plan {
        # Returns what the plan job passes on to the approval and the apply.
        Set-Content $env:GITHUB_OUTPUT ''
        & (Join-Path $repo 'scripts/New-EnvironmentPlan.ps1') -Environment small *>&1 | Out-Null
        $values = @{}
        Get-Content $env:GITHUB_OUTPUT | Where-Object { $_ } | ForEach-Object { $name, $value = $_ -split '=', 2; $values[$name] = $value }
        $values
    }
    function Invoke-Apply {
        param($Plan)
        & (Join-Path $repo 'scripts/Deploy-Environment.ps1') -Environment small -ApprovedInfrastructure $Plan.infrastructure_digest -ApprovedHosts $Plan.session_hosts_digest *>&1 | Out-Null
    }
    function Get-HostsOf { param($World, $Generation) $World.vms.Keys | Where-Object { $World.vms[$_].tags['avd-generation'] -eq $Generation } | Sort-Object }
    function Assert-NothingUnsafe { @((Get-World).events | Where-Object { $_ -match 'UNSAFE|sign-out' }) | Should -BeNullOrEmpty }
}
AfterAll { $env:PATH = $savedPath; $env:AVD_CONFIG_ROOT = $null; $env:FAKE_STATE = $null; $env:GITHUB_OUTPUT = $null }

Describe 'A patch cycle' {
    BeforeEach { Reset-World; Invoke-Deploy }

    It 'opens the first hosts only after closing and checking them' {
        $world = Get-World
        foreach ($name in Get-HostsOf $world blue) {
            $world.vms[$name].allow | Should -BeTrue
            $steps = @($world.events | Where-Object { $_ -match "$name" })
            $steps.IndexOf("close $name") | Should -BeLessThan $steps.IndexOf("check $name passed")
            $steps.IndexOf("check $name passed") | Should -BeLessThan $steps.IndexOf("open $name")
        }
        Assert-NothingUnsafe
    }

    It 'runs the same cycle with hosts that are not joined' {
        Reset-World
        $config = Join-Path $env:AVD_CONFIG_ROOT 'small.tfvars'
        (Get-Content $config -Raw).Replace('features = {', "features = {`n  entra_join = false") | Set-Content $config
        Edit-World { param($w) $w.unjoined = $true }
        Invoke-Deploy
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        Invoke-Deploy

        $world = Get-World
        @(Get-HostsOf $world green).Count | Should -Be 2
        Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
        Get-HostsOf $world blue | ForEach-Object { $world.vms[$_].tags['avd-autoscale-exclude'] | Should -Be 'draining' }
        Assert-NothingUnsafe
    }

    It 'adds, opens, drains, retires and deletes without signing anyone out' {
        $old = @(Get-HostsOf (Get-World) blue)
        Edit-World { param($w) $w.vms[$old[0]].sessions = 3 }
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        Invoke-Deploy

        $world = Get-World
        $new = @(Get-HostsOf $world green)
        $new | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
        $old | ForEach-Object { $world.vms[$_].allow | Should -BeFalse; $world.vms[$_].tags['avd-autoscale-exclude'] | Should -Be 'draining' }
        $world.vms[$old[0]].sessions | Should -Be 3
        # Old hosts close only after every new host is open.
        $world.events.IndexOf("tag $($old[0]) draining") | Should -BeGreaterThan $world.events.IndexOf("open $($new[1])")

        # One old host still has users: it is warned, the empty one stops, nothing is removed yet.
        & (Join-Path $repo 'scripts/Invoke-Retire.ps1') -Environment small *>&1 | Out-Null
        $world = Get-World
        $world.events | Should -Contain "message $($old[0])"
        $world.events | Should -Contain "deallocate $($old[1])"
        $world.events | Should -Not -Contain "deallocate $($old[0])"
        (Get-Content $file -Raw | ConvertFrom-Json).session_hosts.blue.count | Should -Be 2

        # The users leave. The next run proposes the removal, and the deployment deletes the hosts.
        Edit-World { param($w) $w.vms[$old[0]].sessions = 0 }
        & (Join-Path $repo 'scripts/Invoke-Retire.ps1') -Environment small *>&1 | Out-Null
        (Get-Content $file -Raw | ConvertFrom-Json).session_hosts.blue.count | Should -Be 0
        Invoke-Deploy
        @(Get-HostsOf (Get-World) blue) | Should -BeNullOrEmpty
        @(Get-HostsOf (Get-World) green).Count | Should -Be 2
        Assert-NothingUnsafe
    }

    It 'rebuilds a failed host once and then continues' {
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $bad = 'tstsg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
        Edit-World { param($w) $w.bad[$bad] = 1 }
        Invoke-Deploy
        $world = Get-World
        @($world.events | Where-Object { $_ -eq "create $bad" }).Count | Should -Be 2
        $world.vms[$bad].allow | Should -BeTrue
        Assert-NothingUnsafe
    }

    It 'restarts a new host again when Windows asks for it' {
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $slow = 'tstsg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
        Edit-World { param($w) $w.pending = @{ $slow = 2 } }
        Invoke-Deploy
        $world = Get-World
        @($world.events | Where-Object { $_ -eq "create $slow" }).Count | Should -Be 1
        @($world.events | Where-Object { $_ -eq "restart $slow" }).Count | Should -Be 2
        $world.vms[$slow].allow | Should -BeTrue
        Assert-NothingUnsafe
    }

    It 'gives a new host time to settle before another restart' {
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $slow = 'tstsg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
        Edit-World { param($w) $w.pending = @{ $slow = 2 } }
        # The checks last 3 seconds here, so the time to settle never ends. The rebuilt host gets its own first restart.
        Invoke-Deploy -SettleMinutes 1
        $events = @((Get-World).events)
        $first = $events[0..($events.IndexOf("delete $slow"))]
        @($first | Where-Object { $_ -eq "restart $slow" }).Count | Should -Be 1
        Assert-NothingUnsafe
    }

    It 'opens a host only when the customer''s own scripts pass, and reports what they said' {
        $page = (Join-Path $env:AVD_CONFIG_ROOT 'page.html') -replace '\\', '/'
        Add-Content (Join-Path $env:AVD_CONFIG_ROOT 'small.tfvars') "validation = { scripts = [{ name = `"Intranet`", file = `"templates/runner.sh`", run_on = `"runner`", settings = { URL = `"file://$page`" } }] }"
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $env:GITHUB_STEP_SUMMARY = Join-Path $env:AVD_CONFIG_ROOT 'summary.md'
        try {
            { Invoke-Deploy } | Should -Throw '*stay closed*'
            $world = Get-World
            Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeFalse }
            Get-HostsOf $world blue | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
            Get-Content $env:GITHUB_STEP_SUMMARY -Raw | Should -BeLike '*| Intranet | Failed | *does not answer. (exit code 1) |*'

            Set-Content $page 'hello'
            Invoke-Deploy
            $world = Get-World
            Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
            Get-Content $env:GITHUB_STEP_SUMMARY -Raw | Should -BeLike '*| Intranet | Passed | *answers. |*'
        }
        finally { $env:GITHUB_STEP_SUMMARY = $null }
        Assert-NothingUnsafe
    }

    It 'keeps users on the old hosts when a new host keeps failing' {
        $old = @(Get-HostsOf (Get-World) blue)
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $bad = 'tstsg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
        Edit-World { param($w) $w.bad[$bad] = 9 }
        { Invoke-Deploy } | Should -Throw '*stay closed*'
        $world = Get-World
        $old | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
        Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeFalse; $world.events | Should -Not -Contain "open $_" }

        # The scheduled clean-up must leave the old hosts alone, because users depend on them.
        & (Join-Path $repo 'scripts/Invoke-Retire.ps1') -Environment small *>&1 | Out-Null
        $old | ForEach-Object { (Get-World).vms[$_].running | Should -BeTrue }
        Assert-NothingUnsafe
    }

    It 'leaves other machines in the same resource group alone' {
        Edit-World { param($w) $w.vms['payroll'] = @{ registered = $false; allow = $false; sessions = 0; running = $true; rdp = $true; tags = @{ owner = 'finance' } } }
        $before = @((Get-World).events).Count
        & (Join-Path $repo 'scripts/Invoke-Retire.ps1') -Environment small *>&1 | Out-Null
        $world = Get-World
        $world.vms['payroll'].running | Should -BeTrue
        $world.vms['payroll'].tags.Count | Should -Be 1
        @($world.events | Select-Object -Skip $before | Where-Object { $_ -match 'payroll' }) | Should -BeNullOrEmpty
    }

    It 'rolls back to stopped hosts' {
        $old = @(Get-HostsOf (Get-World) blue)
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        Invoke-Deploy
        Edit-World { param($w) foreach ($n in $old) { $w.vms[$n].running = $false; $w.vms[$n].tags['avd-autoscale-exclude'] = 'retired' } }
        & (Join-Path $repo 'scripts/Undo-Rollout.ps1') -Environment small *>&1 | Out-Null
        Invoke-Deploy
        $world = Get-World
        $old | ForEach-Object { $world.vms[$_].allow | Should -BeTrue; $world.vms[$_].running | Should -BeTrue }
        Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeFalse }
        Assert-NothingUnsafe
    }

    It 'refuses to delete hosts that are in use' {
        $before = @((Get-World).vms.Keys)
        Set-Rollout blue '26200.3.1' 2 '' 0
        { Invoke-Deploy } | Should -Throw '*would interrupt users*'
        @((Get-World).vms.Keys | Sort-Object) | Should -Be @($before | Sort-Object)
        Assert-NothingUnsafe
    }
}

Describe 'One stage of the pipeline' {
    BeforeEach { Reset-World }

    It 'builds an environment from nothing, and then has nothing left to do' {
        Edit-World { param($w) $w.infrastructure = $false }
        $plan = Invoke-Plan
        $plan.changes | Should -Be 'true'
        $plan.session_hosts_digest | Should -Be 'unknown'
        Invoke-Apply $plan
        $world = Get-World
        $world.events[0] | Should -Be 'infrastructure'
        Get-HostsOf $world blue | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }

        # The host pool's registration token is always in the plan, but must not ask for another approval.
        (Invoke-Plan).changes | Should -Be 'false'
    }

    It 'creates only the infrastructure while there is no image version' {
        Edit-World { param($w) $w.infrastructure = $false }
        Set-Rollout blue '' 2 '' 0
        Invoke-Apply (Invoke-Plan)
        (Get-World).infrastructure | Should -BeTrue
        (Get-World).vms.Count | Should -Be 0
        (Invoke-Plan).changes | Should -Be 'false'
    }

    It 'changes nothing when the hosts differ from the approved plan' {
        $plan = Invoke-Plan
        Set-Rollout blue '26200.1.1' 3 '' 0
        { Invoke-Apply $plan } | Should -Throw '*Nothing was changed*'
        (Get-World).vms.Count | Should -Be 0
    }

    It 'continues a rollout that stopped halfway, although Terraform has nothing to change' {
        Invoke-Apply (Invoke-Plan)
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        Edit-World { param($w) $w.bad['tstsg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'] = 9 }
        { Invoke-Apply (Invoke-Plan) } | Should -Throw '*stay closed*'
        # Someone may have switched the failed host off. It is made again, so that does not matter.
        $new = @(Get-HostsOf (Get-World) green)
        Edit-World { param($w) $w.bad = @{}; $w.vms[$new[0]].running = $false; $w.events = @() }
        $plan = Invoke-Plan
        $plan.changes | Should -Be 'true'
        Invoke-Apply $plan
        $world = Get-World
        $new | ForEach-Object { $world.events | Should -Contain "create $_" }
        Get-HostsOf $world green | ForEach-Object { $world.vms[$_].allow | Should -BeTrue }
        Get-HostsOf $world blue | ForEach-Object { $world.vms[$_].allow | Should -BeFalse }
        Assert-NothingUnsafe
    }
}

Describe 'Deleting an environment' {
    BeforeEach { Reset-World }

    It 'tries once more when Azure refuses for a moment' {
        Edit-World { param($w) $w.destroy_failures = @{ infrastructure = 1 } }
        & (Join-Path $repo 'scripts/Remove-Environment.ps1') -Environment small -RetrySeconds 0 *>&1 | Out-Null
        $world = Get-World
        $world.infrastructure | Should -BeFalse
        @($world.events) | Should -Be @('destroy session-hosts', 'destroy infrastructure', 'destroy infrastructure')
    }

    It 'fails when Azure refuses twice' {
        Edit-World { param($w) $w.destroy_failures = @{ infrastructure = 2 } }
        { & (Join-Path $repo 'scripts/Remove-Environment.ps1') -Environment small -RetrySeconds 0 *>&1 | Out-Null } | Should -Throw '*destroy failed for infrastructure*'
        (Get-World).infrastructure | Should -BeTrue
    }
}
