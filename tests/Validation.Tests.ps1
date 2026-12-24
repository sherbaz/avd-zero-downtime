# Runs the customer's validation scripts the way the pipeline does, but without Azure.
BeforeDiscovery { $environments = 'test', 'nonprod', 'prod' }
BeforeAll {
    $repo = Split-Path $PSScriptRoot -Parent
    $env:AVD_CONFIG_ROOT = $null
    Import-Module (Join-Path $repo 'scripts/AvdOps.psm1') -Force
    $sessionHost = [pscustomobject]@{ Name = 'host1'; VmId = '/vm/host1'; ImageVersion = '1.2.3' }

    function Get-Settings {
        param([string] $RunOn, [string[]] $Files, [double] $Minutes = 1)
        $scripts = @($Files | ForEach-Object { @{ name = $_; file = "../tests/fixtures/validation/$_"; run_on = $RunOn; timeout_minutes = $Minutes; settings = @{ SERVER = 'files' } } })
        [pscustomobject]@{ Environment = 'test'; HostPool = 'pool'; HostsGroup = 'group'; Validation = @{ scripts = $scripts } }
    }
}

Describe 'Scripts on the runner' {
    It 'passes with the last line as its message' -ForEach 'good.sh', 'good.ps1' {
        $check = Test-RunnerScripts (Get-Settings runner $_) $sessionHost
        $check.Name | Should -Be "Script: $_"
        $check.Ok | Should -BeTrue
        $check.Detail | Should -Be 'host1 in test uses files'
    }
    It 'fails with a message and the exit code' {
        $checks = @(Test-RunnerScripts (Get-Settings runner 'bad.sh', 'bad.ps1', 'throws.ps1') $sessionHost)
        $checks.Ok | Should -Be @($false, $false, $false)
        $checks[0].Detail | Should -Be 'The server does not answer. (exit code 3)'
        $checks[1].Detail | Should -Be 'Not licensed. (exit code 3)'
        $checks[2].Detail | Should -Be 'broken (exit code 1)'
    }
    It 'stops a script that hangs' -ForEach 'slow.sh', 'slow.ps1' {
        $check = Test-RunnerScripts (Get-Settings runner $_ 0.05) $sessionHost
        $check.Ok | Should -BeFalse
        $check.Detail | Should -BeLike 'It did not finish*'
    }
}

Describe 'Scripts on a host' {
    BeforeAll {
        # Runs the file that would go to the host in a process of its own.
        Mock -ModuleName AvdOps Invoke-GuestScript { [pscustomobject]@{ Output = (& pwsh -NoProfile -File $ScriptName) -join "`n"; Error = '' } }
    }
    It 'reports every script, and a bad one does not stop the others' {
        $env:SERVER = 'before'
        $checks = @(Test-HostScripts (Get-Settings host 'bad.ps1', 'throws.ps1', 'good.ps1') $sessionHost)
        $env:SERVER | Should -Be 'before'
        $env:SERVER = $null
        $checks.Name | Should -Be @('Script: bad.ps1', 'Script: throws.ps1', 'Script: good.ps1')
        $checks.Ok | Should -Be @($false, $false, $true)
        $checks[0].Detail | Should -Be 'Not licensed. (exit code 3)'
        $checks[1].Detail | Should -Be 'broken (exit code 1)'
        $checks[2].Detail | Should -Be 'host1 in test uses files'
    }
    It 'stops a script that hangs' {
        $check = Test-HostScripts (Get-Settings host 'slow.ps1' 0.05) $sessionHost
        $check.Ok | Should -BeFalse
        $check.Detail | Should -BeLike 'It did not finish*'
    }
    It 'does nothing without scripts' {
        Test-HostScripts ([pscustomobject]@{ Validation = @{ scripts = @() } }) $sessionHost | Should -BeNullOrEmpty
        Should -Not -Invoke -ModuleName AvdOps Invoke-GuestScript
    }
    It 'fits many long messages into the 4 KB that Azure returns' {
        $script = Join-Path $TestDrive 'long.ps1'
        Set-Content $script "'x' * 1000"
        $file = [IO.Path]::GetRelativePath((Join-Path $repo 'validation'), $script)
        $scripts = @(1..12 | ForEach-Object { @{ name = "Check number $_"; file = $file; run_on = 'host'; timeout_minutes = 1; settings = @{} } })
        $checks = @(Test-HostScripts ([pscustomobject]@{ Environment = 'test'; HostPool = 'p'; HostsGroup = 'g'; Validation = @{ scripts = $scripts } }) $sessionHost)
        $checks.Count | Should -Be 12
        ($checks | ConvertTo-Json -Compress).Length | Should -BeLessThan 4096
    }
}

Describe 'When they run' {
    It 'waits until the standard checks have passed' {
        Mock -ModuleName AvdOps Test-Extensions { }
        Mock -ModuleName AvdOps Test-AvdHealth { New-Check 'AVD health' $script:healthy }
        Mock -ModuleName AvdOps Test-Guest { }
        $settings = Get-Settings runner 'good.sh'
        $settings | Add-Member Features @{ entra_join = $true }
        $script:healthy = $false
        (Test-SessionHost $settings $sessionHost '1.0').Name | Should -Be 'AVD health'
        $script:healthy = $true
        (Test-SessionHost $settings $sessionHost '1.0').Name | Should -Be @('AVD health', 'Script: good.sh')
    }
    It 'refuses a script that does not exist' {
        { Get-ValidationScripts (Get-Settings host 'gone.ps1') } | Should -Throw '*does not exist*'
    }
}

Describe 'The templates' {
    It 'checks a service on a host' {
        function Get-Service { param($Name) if ($Name -eq 'Spooler') { [pscustomobject]@{ Status = 'Running' } } }
        $template = Join-Path $repo 'validation/templates/Host.ps1'
        try {
            $env:SERVICE = 'Spooler'
            & $template | Should -Be 'The service Spooler is running.'
            $LASTEXITCODE | Should -Be 0
            $env:SERVICE = 'Gone'
            & $template | Should -Be 'The service Gone is not installed.'
            $LASTEXITCODE | Should -Be 1
        }
        finally { $env:SERVICE = $null }
    }
    It 'checks the size of a host from the runner' {
        function az { $global:LASTEXITCODE = 0; 'Standard_D4as_v5' }
        $template = Join-Path $repo 'validation/templates/Runner.ps1'
        try {
            $env:EXPECTED_SIZE = 'Standard_D4as_v5'
            & $template | Should -Be 'The size is Standard_D4as_v5.'
            $env:EXPECTED_SIZE = 'Standard_D2as_v5'
            & $template | Should -BeLike 'The size is Standard_D4as_v5 instead*'
            $LASTEXITCODE | Should -Be 1
        }
        finally { $env:EXPECTED_SIZE = $null }
    }
    It 'checks an address from the runner' {
        $settings = Get-Settings runner 'x'
        $settings.Validation.scripts[0].file = 'templates/runner.sh'
        $page = Join-Path $TestDrive 'page.html'
        Set-Content $page 'hello'
        $settings.Validation.scripts[0].settings = @{ URL = "file://$page" }
        (Test-RunnerScripts $settings $sessionHost).Ok | Should -BeTrue
        $settings.Validation.scripts[0].settings = @{ URL = "file://$page.gone" }
        (Test-RunnerScripts $settings $sessionHost).Detail | Should -BeLike '*does not answer. (exit code 1)'
    }
}

Describe 'The scripts of <_>' -ForEach $environments {
    It 'exist and have no syntax errors' {
        foreach ($item in Get-ValidationScripts (Get-AvdSettings $_)) {
            if ($item.Path -like '*.sh') {
                $problem = & bash -n $item.Path 2>&1
                $LASTEXITCODE | Should -Be 0 -Because "$problem"
                continue
            }
            $errors = $null
            $null = [Management.Automation.Language.Parser]::ParseFile($item.Path, [ref]$null, [ref]$errors)
            $errors | Should -BeNullOrEmpty -Because $item.Path
        }
    }
}
