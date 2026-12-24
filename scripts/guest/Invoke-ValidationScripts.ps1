# Runs the customer's validation scripts on a host that is closed to users, and prints one JSON list of results.
# The pipeline puts the scripts in here. Each one runs in its own process, as SYSTEM.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$jobs = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__JOBS__')) | ConvertFrom-Json
$folder = Join-Path ([IO.Path]::GetTempPath()) "avd-validation-$([guid]::NewGuid())"
$null = New-Item -Path $folder -ItemType Directory
$checks = New-Object System.Collections.Generic.List[object]
# Azure returns at most 4 KB of output, so the messages share that space.
$space = [math]::Min(300, [math]::Floor(2400 / @($jobs).Count))

try {
    foreach ($job in $jobs) {
        $ok = $false
        $before = @{}
        try {
            $file = Join-Path $folder 'check.ps1'
            # With a byte order mark, because Windows PowerShell reads other files as ANSI.
            $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($job.content)).TrimStart([char]0xFEFF)
            [IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding $true))
            foreach ($item in $job.variables.PSObject.Properties) {
                $before[$item.Name] = [Environment]::GetEnvironmentVariable($item.Name)
                [Environment]::SetEnvironmentVariable($item.Name, $item.Value)
            }

            $start = @{
                FilePath               = (Get-Process -Id $PID).Path
                # Turns an error into a message on one line.
                ArgumentList           = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command `"try { & '$file'; if (`$?) { exit 0 }; exit [math]::Max(1, `$LASTEXITCODE) } catch { `$_.Exception.Message; exit 1 }`""
                RedirectStandardOutput = Join-Path $folder 'output.txt'
                RedirectStandardError  = Join-Path $folder 'error.txt'
                PassThru               = $true
            }
            $process = Start-Process @start
            # Without this, Windows PowerShell does not remember the exit code.
            $null = $process.Handle
            if ($process.WaitForExit($job.seconds * 1000)) {
                $process.WaitForExit()
                $lines = @(Get-Content $start.RedirectStandardError, $start.RedirectStandardOutput | Where-Object { "$_".Trim() })
                $ok = $process.ExitCode -eq 0
                $detail = if ($lines) { "$($lines[-1])".Trim() } elseif (-not $ok) { 'It wrote no message.' } else { '' }
                if (-not $ok) { $detail = "$detail (exit code $($process.ExitCode))" }
            }
            else {
                if ($env:OS -eq 'Windows_NT') { $null = & taskkill.exe /PID $process.Id /T /F 2>&1 } else { $process.Kill() }
                $detail = "It did not finish in $($job.seconds) seconds."
            }
        }
        catch { $detail = "$($_.Exception.Message)" }
        finally { foreach ($name in $before.Keys) { [Environment]::SetEnvironmentVariable($name, $before[$name]) } }
        if ($detail.Length -gt $space) { $detail = $detail.Substring(0, $space) }
        $checks.Add([pscustomobject]@{ n = "Script: $($job.name)"; ok = $ok; d = $detail })
    }
}
finally { Remove-Item $folder -Recurse -Force -ErrorAction SilentlyContinue }

Write-Output ('AVDRESULT:' + (ConvertTo-Json -InputObject $checks.ToArray() -Compress))
