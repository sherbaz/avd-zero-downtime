# Checks the files under config/ and that the copies of shared Terraform files are the same.
BeforeDiscovery { $all = 'images', 'test', 'nonprod', 'prod' }

BeforeAll {
    $repo = Split-Path $PSScriptRoot -Parent
    $env:AVD_CONFIG_ROOT = $null
    Import-Module (Join-Path $repo 'scripts/AvdOps.psm1') -Force

    function Read-Variables {
        # Reads tfvars files with the given variable declarations.
        param([string] $Declarations, [string[]] $Names, [string[]] $Files)
        $folder = New-Item (Join-Path $TestDrive ([guid]::NewGuid())) -ItemType Directory
        Set-Content (Join-Path $folder 'variables.tf') $Declarations
        $text = "jsonencode({ $(($Names | ForEach-Object { "$_ = var.$_" }) -join ', ') })" | & terraform "-chdir=$folder" console @Files
        if ($LASTEXITCODE -ne 0) { throw 'terraform console failed.' }
        ($text -join '') | ConvertFrom-Json | ConvertFrom-Json -AsHashtable
    }
    function Find-Unknown {
        # Lists settings that are in the file but that the code does not know. Terraform ignores those without a word.
        param($Written, $Known, [string] $Path)
        if ($Written -is [System.Collections.IDictionary]) {
            foreach ($key in $Written.Keys) {
                if ($Known -isnot [System.Collections.IDictionary] -or -not $Known.Contains($key)) { "$Path.$key" }
                else { Find-Unknown $Written[$key] $Known[$key] "$Path.$key" }
            }
        }
        elseif ($Written -is [array]) { for ($i = 0; $i -lt $Written.Count; $i++) { Find-Unknown $Written[$i] $Known[$i] "$Path[$i]" } }
    }
}

Describe 'config/<_>.tfvars' -ForEach $all {
    It 'is valid' { (Get-AvdSettings $_).Environment | Should -Be $_ }
    It 'has no misspelled settings' {
        $files = @(Get-VarFileArguments $_)
        $names = @($files | ForEach-Object { $path = $_ -replace '^-var-file='
                if ($path -like '*.json') { (Get-Content $path -Raw | ConvertFrom-Json -AsHashtable).Keys }
                else { Select-String -Path $path -Pattern '^(\w+)\s*=' | ForEach-Object { $_.Matches[0].Groups[1].Value } } } | Sort-Object -Unique)
        $declared = Get-Content (Join-Path $repo "terraform/$(@(Get-EnvironmentStacks $_)[0])/variables.tf") -Raw
        $names | Where-Object { $declared -notmatch "variable `"$_`"" } | Should -BeNullOrEmpty
        $written = Read-Variables (($names | ForEach-Object { "variable `"$_`" {}" }) -join "`n") $names $files
        $known = Read-Variables $declared $names $files
        Find-Unknown $written $known 'config' | Should -BeNullOrEmpty
    }
}

Describe 'Rules between environments' {
    It 'gives every environment its own network and state' {
        $settings = 'test', 'nonprod', 'prod' | ForEach-Object { Get-AvdSettings $_ }
        @($settings.State.container | Sort-Object -Unique).Count | Should -Be 3
        $ranges = 'test', 'nonprod', 'prod' | ForEach-Object { Select-String -Path (Join-Path $repo "config/$_.tfvars") -Pattern 'address_space\s*=\s*"(.+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value } }
        @($ranges | Sort-Object -Unique).Count | Should -Be 3
    }
    It 'can be read in a dry run of the setup script' {
        # Only a script that is started with -File passes its dry run on to the module.
        $output = & pwsh -NoProfile -File (Join-Path $repo 'bootstrap/Initialize-Environment.ps1') -Environment test -Repository example/avd `
            -SubscriptionId 00000000-0000-0000-0000-000000000001 -HideIds -WhatIf 2>&1
        $LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
        $output -join "`n" | Should -BeLike "*Set up 'test'*"
    }
    It 'never lets production be destroyed' { (Get-AvdSettings prod).AllowDestroy | Should -BeFalse }
    It 'uses the same variables and names in both stacks' {
        foreach ($name in 'variables.tf', 'locals.tf') {
            Get-Content (Join-Path $repo "terraform/session-hosts/$name") -Raw | Should -BeExactly (Get-Content (Join-Path $repo "terraform/infrastructure/$name") -Raw)
        }
    }
}
