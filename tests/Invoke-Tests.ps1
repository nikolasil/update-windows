# Runs every test in tests\ (Pester 5 or newer). Updates nothing; no admin rights needed.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
# The test files run side by side, each in a PowerShell of its own (-AtOnce of them at a time; 1 runs
# them one after another in this one, with every test's name shown).
# Exits with the number of failed tests (0 = all passed).
param(
    # Run only tests whose full name matches, e.g. "*winget*".
    [string]$Filter,
    # How many test files run at the same time.
    [int]$AtOnce = [math]::Min(6, [math]::Max(1, [Environment]::ProcessorCount)),
    # A test file still running after this long is stopped and counted as failed (it hangs).
    [int]$FileMinutes = 10
)

$pester = Get-Module -ListAvailable Pester | Where-Object { $_.Version -ge [version]'5.0' } | Sort-Object Version -Descending | Select-Object -First 1
if (-not $pester) {
    Write-Host 'The tests need Pester 5 or newer (Windows comes with the old Pester 3). Install it once with:' -ForegroundColor Yellow
    Write-Host '  Install-Module Pester -Scope CurrentUser -Force -SkipPublisherCheck'
    exit 1
}

# One after another, in this PowerShell.
if ($AtOnce -le 1) {
    Import-Module $pester.Path -Force
    $config = New-PesterConfiguration
    $config.Run.Path = $PSScriptRoot
    $config.Run.PassThru = $true
    $config.Output.Verbosity = 'Detailed'
    if ($Filter) { $config.Filter.FullName = $Filter }
    if ($env:CI) { $config.TestResult.Enabled = $true; $config.TestResult.OutputPath = Join-Path $PSScriptRoot 'test-results.xml' }
    $result = Invoke-Pester -Configuration $config
    # A file that fails to load (a syntax error, say) is a failed container, not a failed test.
    $noTests = -not $Filter -and ($result.PassedCount + $result.FailedCount + $result.SkippedCount) -eq 0
    exit ($result.FailedCount + $result.FailedContainersCount + [int]$noTests)
}

# Every Pester makes this key when it isn't there; on a new PC two at the same moment would be in each other's way.
if (-not (Test-Path 'HKCU:\Software\Pester')) { [void](New-Item 'HKCU:\Software\Pester' -ErrorAction SilentlyContinue) }

# Side by side: the biggest files first, so a long one doesn't start last.
$files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' | Sort-Object Length -Descending)
$work = Join-Path ([IO.Path]::GetTempPath()) "update-windows-test-run-$PID"
New-Item -ItemType Directory -Force -Path $work | Out-Null
$started = Get-Date
$running = @{}
$done = New-Object 'System.Collections.Generic.List[object]'
$queue = New-Object 'System.Collections.Generic.Queue[object]'
foreach ($f in $files) { $queue.Enqueue($f) }
try {
    while ($queue.Count -or $running.Count) {
        while ($queue.Count -and $running.Count -lt $AtOnce) {
            $f = $queue.Dequeue()
            $name = $f.BaseName -replace '\.Tests$'
            $counts = Join-Path $work "$name.json"
            $xml = if ($env:CI) { Join-Path $PSScriptRoot "test-results-$name.xml" } else { '' }
            # Each file in a PowerShell of its own; it writes its counts and failures to $counts.
            $script = @"
`$ErrorActionPreference = 'Continue'
Import-Module '$($pester.Path)' -Force
`$c = New-PesterConfiguration
`$c.Run.Path = '$($f.FullName)'
`$c.Run.PassThru = `$true
`$c.Output.Verbosity = 'None'
$(if ($Filter) { "`$c.Filter.FullName = '$($Filter -replace "'", "''")'" })
$(if ($xml) { "`$c.TestResult.Enabled = `$true; `$c.TestResult.OutputPath = '$xml'" })
`$r = Invoke-Pester -Configuration `$c 3>`$null
# A file that fails to load (a syntax error, say) is a failed container, not a failed test: count it
# too, and a file in which no test ran (unless a filter was given).
`$loadFailures = @(`$r.Containers | Where-Object { `$_.Result -eq 'Failed' -and -not `$_.FailedCount } | ForEach-Object {
    `$why = @(`$_.ErrorRecord)[0]
    "'" + `$_.Name + "' did not load: " + `$(if (`$why) { `$why.ToString() } else { 'unknown error' }) })
# A setup (BeforeAll) that failed: its tests only say that they did not run.
`$roots = @(`$r.Containers | ForEach-Object { `$_.Blocks[0].Root } | Where-Object { `$_ })   # the file's own setup
`$setups = @(`$roots + @(`$r.FailedBlocks) | Where-Object { `$_.ErrorRecord } | ForEach-Object { 'setup of ' + `$_.ExpandedPath + ': ' + ((`$_.ErrorRecord | ForEach-Object { "`$_ `$(`$_.InvocationInfo.PositionMessage)" }) -join ' | ') })
`$noTests = (`$r.PassedCount + `$r.FailedCount + `$r.SkippedCount) -eq 0 -and -not `$loadFailures -and $(if ($Filter) { '$false' } else { '$true' })
if (`$noTests) { `$loadFailures = @('no test ran in this file') }
@{ Passed = `$r.PassedCount; Failed = `$r.FailedCount + `$loadFailures.Count; Skipped = `$r.SkippedCount
   Failures = @(`$setups + @(`$r.Failed | ForEach-Object { `$_.ExpandedPath + ': ' + `$_.ErrorRecord[0].Exception.Message }) + `$loadFailures) } |
    ConvertTo-Json -Depth 3 | Set-Content -LiteralPath '$counts' -Encoding UTF8
"@
            $scriptPath = Join-Path $work "$name.ps1"
            Set-Content -LiteralPath $scriptPath -Value $script -Encoding UTF8
            $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptPath`"" `
                -WindowStyle Hidden -PassThru -RedirectStandardOutput (Join-Path $work "$name.out") -RedirectStandardError (Join-Path $work "$name.err")
            $running[$name] = @{ Process = $p; Counts = $counts; Started = Get-Date }
        }
        Start-Sleep -Milliseconds 300
        foreach ($name in @($running.Keys)) {
            $r = $running[$name]
            $late = ((Get-Date) - $r.Started).TotalMinutes -ge $FileMinutes
            if (-not $r.Process.HasExited -and -not $late) { continue }
            if (-not $r.Process.HasExited) { $r.Process.Kill(); $r.Process.WaitForExit(); Remove-Item -LiteralPath $r.Counts -ErrorAction SilentlyContinue }
            $running.Remove($name)
            $c = if (Test-Path -LiteralPath $r.Counts) { Get-Content -LiteralPath $r.Counts -Raw | ConvertFrom-Json }
            if (-not $c) {
                $err = (Get-Content -LiteralPath (Join-Path $work "$name.err") -ErrorAction SilentlyContinue) -join "`n"
                $why = if ($late) { "still running after $FileMinutes min, so stopped (a test hangs)" } else { "the tests didn't finish. $err" }
                $c = [pscustomobject]@{ Passed = 0; Failed = 1; Skipped = 0; Failures = @("${name}: $why") }
            }
            $secs = [math]::Round(((Get-Date) - $r.Started).TotalSeconds)
            $colour = if ($c.Failed) { 'Red' } else { 'Green' }
            Write-Host ("{0,-10} {1,4} passed, {2} failed  ({3} s)" -f $name, $c.Passed, $c.Failed, $secs) -ForegroundColor $colour
            foreach ($x in @($c.Failures)) { Write-Host "  $x" -ForegroundColor Red }
            $done.Add($c)
        }
    }
} finally {
    foreach ($r in $running.Values) { if (-not $r.Process.HasExited) { $r.Process.Kill() } }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

$passed = ($done | Measure-Object Passed -Sum).Sum
$failed = ($done | Measure-Object Failed -Sum).Sum
$skipped = ($done | Measure-Object Skipped -Sum).Sum
Write-Host ''
Write-Host "Tests: $passed passed, $failed failed$(if ($skipped) { ", $skipped skipped" }), in $([math]::Round(((Get-Date) - $started).TotalSeconds)) s." -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })
exit $failed
