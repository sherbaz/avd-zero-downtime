# Runs the real scripts against a fake Azure and a fake Terraform, through a whole patch cycle.
BeforeAll {
    $repo = Split-Path $PSScriptRoot -Parent
    $savedPath = $env:PATH
    # Git on Windows does not keep the executable flag.
    if (-not $IsWindows) { chmod +x (Join-Path $PSScriptRoot 'fakes/az') (Join-Path $PSScriptRoot 'fakes/terraform') }
    $env:PATH = (Join-Path $PSScriptRoot 'fakes') + [IO.Path]::PathSeparator + $env:PATH

    function Reset-World {
        $env:AVD_SETTINGS_ROOT = Join-Path $TestDrive ([guid]::NewGuid())
        $folder = Join-Path $env:AVD_SETTINGS_ROOT 'environments/small'
        New-Item $folder -ItemType Directory -Force | Out-Null
        $settings = Get-Content (Join-Path $PSScriptRoot 'fixtures/environments/small/environment.json') -Raw | ConvertFrom-Json -AsHashtable
        $settings.rollout = @{ validation_timeout_minutes = 0.05; canary_watch_minutes = 0; rollback_window_hours = 0; warn_every_hours = 0; active_session_limit_hours = 72 }
        $settings | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $folder 'environment.json')
        $script:file = Join-Path $folder 'session-hosts.json'
        $env:FAKE_STATE = Join-Path $env:AVD_SETTINGS_ROOT 'state.json'
        @{ vms = @{}; bad = @{}; events = @() } | ConvertTo-Json | Set-Content $env:FAKE_STATE
        Set-Rollout blue '26200.1.1' 2 '' 0
    }
    function Set-Rollout {
        param($Active, $Blue, $BlueCount, $Green, $GreenCount)
        @{ active_generation = $Active; session_hosts = @{ blue = @{ image_version = $Blue; count = $BlueCount }; green = @{ image_version = $Green; count = $GreenCount } } } |
            ConvertTo-Json -Depth 5 | Set-Content $script:file
    }
    function Get-World { Get-Content $env:FAKE_STATE -Raw | ConvertFrom-Json -AsHashtable }
    function Edit-World { param([scriptblock] $Change) $w = Get-World; & $Change $w; $w | ConvertTo-Json -Depth 8 | Set-Content $env:FAKE_STATE }
    function Invoke-Deploy { & (Join-Path $repo 'scripts/Deploy-SessionHosts.ps1') -Environment small -PollSeconds 1 -ReportFolder (Join-Path $TestDrive 'reports') *>&1 | Out-Null }
    function Get-HostsOf { param($World, $Generation) $World.vms.Keys | Where-Object { $World.vms[$_].tags['avd-generation'] -eq $Generation } | Sort-Object }
    function Assert-NothingUnsafe { @((Get-World).events | Where-Object { $_ -match 'UNSAFE|sign-out' }) | Should -BeNullOrEmpty }
}
AfterAll { $env:PATH = $savedPath; $env:AVD_SETTINGS_ROOT = $null; $env:FAKE_STATE = $null }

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
        $bad = 'tstg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
        Edit-World { param($w) $w.bad[$bad] = 1 }
        Invoke-Deploy
        $world = Get-World
        @($world.events | Where-Object { $_ -eq "create $bad" }).Count | Should -Be 2
        $world.vms[$bad].allow | Should -BeTrue
        Assert-NothingUnsafe
    }

    It 'keeps users on the old hosts when a new host keeps failing' {
        $old = @(Get-HostsOf (Get-World) blue)
        Set-Rollout green '26200.1.1' 2 '26200.2.1' 2
        $bad = 'tstg' + [Convert]::ToHexString([Security.Cryptography.SHA1]::HashData([Text.Encoding]::UTF8.GetBytes('26200.2.1'))).ToLower().Substring(0, 4) + '01'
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
