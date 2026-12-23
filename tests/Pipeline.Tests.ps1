# Approval, proposals and the order of the pipeline.
BeforeAll {
    $repo = Split-Path $PSScriptRoot -Parent
    $savedPath = $env:PATH
    # Git on Windows does not keep the executable flag.
    if (-not $IsWindows) { chmod +x (Join-Path $PSScriptRoot 'fakes/gh') (Join-Path $PSScriptRoot 'fakes/terraform') }
    $env:PATH = (Join-Path $PSScriptRoot 'fakes') + [IO.Path]::PathSeparator + $env:PATH

    function Reset-Config {
        # The real config files, with every environment switched on.
        $env:AVD_CONFIG_ROOT = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item $env:AVD_CONFIG_ROOT -ItemType Directory | Out-Null
        foreach ($file in Get-ChildItem (Join-Path $repo 'config')) {
            (Get-Content $file.FullName -Raw) -replace '(?m)^enabled\s*=\s*false', 'enabled = true' |
                Set-Content (Join-Path $env:AVD_CONFIG_ROOT $file.Name) -NoNewline
        }
        $env:GITHUB_OUTPUT = Join-Path $env:AVD_CONFIG_ROOT 'output.txt'
        Set-Content $env:GITHUB_OUTPUT ''
    }
    function Set-Hosts {
        param($Environment, $Blue, $BlueCount = 2, $Green = '', $GreenCount = 0)
        @{ active_generation = 'blue'; session_hosts = @{ blue = @{ image_version = $Blue; count = $BlueCount }; green = @{ image_version = $Green; count = $GreenCount } } } |
            ConvertTo-Json -Depth 5 | Set-Content (Join-Path $env:AVD_CONFIG_ROOT "$Environment.hosts.tfvars.json")
    }
    function Get-ActiveImage {
        param($Environment)
        $content = Get-Content (Join-Path $env:AVD_CONFIG_ROOT "$Environment.hosts.tfvars.json") -Raw | ConvertFrom-Json -AsHashtable
        $content.session_hosts[$content.active_generation].image_version
    }
}
AfterAll {
    $env:PATH = $savedPath
    foreach ($name in 'AVD_CONFIG_ROOT', 'GITHUB_OUTPUT', 'FAKE_REVIEWERS') { [Environment]::SetEnvironmentVariable($name, $null) }
}

Describe 'Approving production' {
    BeforeAll { function Test-It { param($Reviewers) $env:FAKE_REVIEWERS = $Reviewers; & (Join-Path $repo 'scripts/Test-Approval.ps1') -Environment prod *>&1 | Out-Null } }

    It 'continues when GitHub required a reviewer' { { Test-It 1 } | Should -Not -Throw }
    It 'stops when nobody had to approve' { { Test-It 0 } | Should -Throw '*no required reviewers*' }
    It 'stops when GitHub does not answer' { { Test-It '' } | Should -Throw '*nothing was changed*' }
}

Describe 'Proposing a new image' {
    BeforeAll { function Invoke-Proposal { & (Join-Path $repo 'scripts/New-RolloutProposal.ps1') @args *>&1 | Out-Null } }
    BeforeEach { Reset-Config; 'test', 'nonprod', 'prod' | ForEach-Object { Set-Hosts $_ '1.0.0' } }

    It 'moves all environments in one change' {
        Invoke-Proposal -GalleryVersion '2.0.0' -MarketplaceVersion '26200.2.1'
        Get-ActiveImage test | Should -Be '26200.2.1'
        Get-ActiveImage nonprod | Should -Be '2.0.0'
        Get-ActiveImage prod | Should -Be '2.0.0'
    }
    It 'never gives production an image that nonprod does not have' {
        Set-Hosts nonprod '1.0.0' 2 '0.9.0' 2
        Invoke-Proposal -GalleryVersion '2.0.0' -MarketplaceVersion '26200.2.1'
        Get-ActiveImage prod | Should -Be '1.0.0'
        { Invoke-Proposal -Environments prod -GalleryVersion '2.0.0' } | Should -Not -Throw
        Get-ActiveImage prod | Should -Be '1.0.0'
    }
    It 'lets production catch up once nonprod has the image' {
        Set-Hosts nonprod '2.0.0'
        Invoke-Proposal -Environments prod -GalleryVersion '2.0.0'
        Get-ActiveImage prod | Should -Be '2.0.0'
    }
    It 'leaves gallery environments alone without a gallery version' {
        Invoke-Proposal -MarketplaceVersion '26200.2.1'
        Get-ActiveImage test | Should -Be '26200.2.1'
        Get-ActiveImage prod | Should -Be '1.0.0'
    }
}

Describe 'Order of the pipeline' {
    BeforeAll {
        $text = Get-Content (Join-Path $repo '.github/workflows/deploy.yml') -Raw
        function Get-Job { param($Name) [regex]::Match($text, "(?ms)^  ${Name}:\n.*?(?=^  \w+:\n|\z)").Value }
    }
    It 'starts <job> only after <before>' -ForEach @(@{ job = 'nonprod'; before = 'test' }, @{ job = 'prod'; before = 'nonprod' }, @{ job = 'prod'; before = 'test' }) {
        Get-Job $job | Should -Match "needs: \[[^\]]*\b$before\b"
        Get-Job $job | Should -Match "needs\.$before\.result == 'success'"
    }
    It 'asks for an approval for production' { Get-Job prod | Should -Match 'approval: true' }
    It 'applies only after the approval' {
        $stage = Get-Content (Join-Path $repo '.github/workflows/environment.yml') -Raw
        $stage | Should -Match 'environment: \$\{\{ inputs\.environment \}\}-approval'
        $stage | Should -Match "needs: \[plan, approve\]"
        $stage | Should -Match "needs\.approve\.result == 'success' \|\| !inputs\.approval"
    }
    It 'reads which environments are on, in order' {
        Reset-Config
        & (Join-Path $repo 'scripts/Read-Config.ps1') -List *>&1 | Out-Null
        Get-Content $env:GITHUB_OUTPUT | Should -Contain 'enabled=["images","test","nonprod","prod"]'
        Get-Content $env:GITHUB_OUTPUT | Should -Contain 'first=test'
    }
}

Describe 'The setup script' {
    BeforeAll {
        $setup = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repo 'bootstrap/Initialize-Environment.ps1'), [ref]$null, [ref]$null)
        $names = 'Invoke-Gh', 'Set-GitHubEnvironment', 'Set-Approver', 'Set-ConfigValue', 'Grant-Role'
        $setup.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -in $names }, $true) |
            ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
        $Repository = 'contoso/avd'
        # Records every call. "input" is what was sent to GitHub.
        function gh {
            $sent = @($input) -join ''
            $calls.Add([pscustomobject]@{ Line = $args -join ' '; Body = if ($sent) { $sent | ConvertFrom-Json } })
            $global:LASTEXITCODE = 0
            if ("$args" -match '^api users/') { '11' } elseif ("$args" -match '^api orgs/contoso/teams/ops ') { '22' }
        }
    }
    BeforeEach { $calls = [Collections.Generic.List[object]]::new() }

    It 'makes people and teams required reviewers, on the main branch only' {
        Set-Approver 'prod-approval' @('alex', 'contoso/ops')
        $body = ($calls | Where-Object Line -Match 'PUT repos/contoso/avd/environments/prod-approval').Body
        $body.reviewers.type | Should -Be @('User', 'Team')
        $body.reviewers.id | Should -Be @(11, 22)
        $body.deployment_branch_policy.custom_branch_policies | Should -BeTrue
        $calls.Line | Should -Contain 'api --method POST repos/contoso/avd/environments/prod-approval/deployment-branch-policies -f name=main -f type=branch'
    }
    It 'lists the roles instead of assigning them when asked to' {
        function Invoke-Az { throw 'Nothing may be assigned.' }
        $assignRoles = $false
        $leftToYou = [Collections.Generic.List[string]]::new()
        Grant-Role 'id-1' 'Contributor' '/subscriptions/x'
        $leftToYou | Should -Be 'Contributor | object ID id-1 | /subscriptions/x'
    }
    It 'may assign every role that Terraform assigns, and no other' {
        $script = Get-Content (Join-Path $repo 'bootstrap/Initialize-Environment.ps1') -Raw
        $allowed = [regex]::Matches($script, "(?m)^    '([^']+)' = '[0-9a-f-]{36}'") | ForEach-Object { $_.Groups[1].Value }
        $used = @([regex]::Matches((Get-Content (Join-Path $repo 'terraform/infrastructure/main.tf') -Raw), 'role = "([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) + 'Reader'
        $allowed | Sort-Object | Should -Be @($used | Sort-Object -Unique)
    }
    It 'lets pull requests use the read-only environment' {
        Set-GitHubEnvironment 'prod-plan' -AnyBranch
        $calls.Count | Should -Be 1
        $calls[0].Body.deployment_branch_policy | Should -BeNullOrEmpty
    }
    It 'fills in <_>.tfvars' -ForEach 'images', 'test', 'nonprod', 'prod' {
        Reset-Config
        # Imported here so that it reads the copies.
        Import-Module (Join-Path $repo 'scripts/AvdOps.psm1') -Force
        Copy-Item (Join-Path $repo "config/$_.tfvars") $env:AVD_CONFIG_ROOT -Force
        $settingsFile = Join-Path $env:AVD_CONFIG_ROOT "$_.tfvars"
        foreach ($name in 'tenant_id', 'subscription_id', 'deploy_client_id', 'plan_client_id', 'storage_account') { Set-ConfigValue $name '"1234"' }
        Set-ConfigValue 'enabled' 'true'
        $settings = Get-AvdSettings $_
        $settings.Enabled | Should -BeTrue
        $settings.Azure.Values | Sort-Object -Unique | Should -Be '1234'
        $settings.State.storage_account | Should -Be '1234'
    }
}
