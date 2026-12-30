# The step runner, the step files and the settings files.

BeforeDiscovery {
    $repo = Split-Path $PSScriptRoot -Parent
    $scriptFiles = @(Get-ChildItem $repo -Recurse -Include *.ps1, *.psd1 | ForEach-Object { $_.FullName.Substring($repo.Length + 1) })
}

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'Files' {
    It '<_> parses' -ForEach $scriptFiles {
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $RepoRoot $_), [ref]$tok, [ref]$errs)
        $errs | Should -BeNullOrEmpty
    }

    It 'settings.psd1 only uses known settings' {
        $defaults = Get-DefaultSettings
        $unknown = @((Import-PowerShellDataFile (Join-Path $RepoRoot 'settings.psd1')).Keys | Where-Object { -not $defaults.ContainsKey($_) })
        $unknown | Should -BeNullOrEmpty
    }

    It 'settings.psd1 documents every setting' {
        $text = Get-Content (Join-Path $RepoRoot 'settings.psd1') -Raw
        $missing = @((Get-DefaultSettings).Keys | Where-Object { $text -notmatch "(?m)^\s*$_\s*=" })
        $missing | Should -BeNullOrEmpty
    }

    It 'settings.local.psd1 overrides settings.psd1, and unknown settings are ignored' {
        $main = Join-Path $TestTemp 'main.psd1'; $local = Join-Path $TestTemp 'local.psd1'
        Set-Content $main "@{ MinFreeSpaceGB = 20; PushNotifyWhen = 'always' }"
        Set-Content $local "@{ PushNotifyUrl = 'https://ntfy.sh/x'; MinFreeSpaceGB = 5; NoSuchSetting = 1 }"
        $s = Read-Settings $main $local 6>$null
        $s.MinFreeSpaceGB | Should -Be 5
        $s.PushNotifyWhen | Should -Be 'always'
        $s.PushNotifyUrl | Should -Be 'https://ntfy.sh/x'
        $s.ContainsKey('NoSuchSetting') | Should -BeFalse
    }

    It 'a missing settings.local.psd1 is fine' {
        (Read-Settings (Join-Path $RepoRoot 'settings.psd1') (Join-Path $TestTemp 'none.psd1')).Count | Should -Be (Get-DefaultSettings).Count
    }
}

Describe 'Loading a script file' {
    BeforeAll {
        $steps = Join-Path $TestTemp 'own steps'; New-Item -ItemType Directory -Force -Path $steps | Out-Null
        function Set-Script([string]$Name, [string]$Text, $Encoding = [Text.Encoding]::ASCII) { [IO.File]::WriteAllText("$steps\$Name", $Text, $Encoding) }
    }
    It 'keeps its folder and its name' {
        Set-Script 'where.ps1' '$PSScriptRoot; $PSCommandPath'
        @(& (Get-ScriptFile "$steps\where.ps1")) | Should -Be @($steps, "$steps\where.ps1")
        Remove-Item -LiteralPath "$steps\where.ps1"
    }
    It 'takes one that was read ahead, once, and reads the others itself' {
        . (Join-Path $RepoRoot 'lib\WarmUp.ps1')
        Set-Script 'ahead.ps1' '$PSScriptRoot; "one"'; Set-Script 'wrong.ps1' 'function X {'
        $files = "$steps\ahead.ps1", "$steps\wrong.ps1", "$RepoRoot\lib\Session.ps1"
        $WarmUp = Start-WarmUp $RepoRoot $files
        $until = (Get-Date).AddSeconds(60)
        while (@($WarmUp.Shells | Where-Object { "$($_.InvocationStateInfo.State)" -eq 'Running' }).Count -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 20 }
        try {
            # Both threads finished, without an error.
            foreach ($s in $WarmUp.Shells) { "$($s.InvocationStateInfo.State) $($s.Streams.Error)" | Should -Be 'Completed ' }
            $WarmUp.Ready.Count | Should -BeGreaterThan 40   # with the steps
            $script = Get-ScriptFile "$steps\ahead.ps1"
            $script | Should -BeOfType [scriptblock]
            @(& $script) | Should -Be @($steps, 'one')
            # Changed after that (your own steps): what it says now.
            Set-Script 'ahead.ps1' '"two"'
            & (Get-ScriptFile "$steps\ahead.ps1") | Should -Be 'two'
            # The path itself, to say what is wrong.
            Get-ScriptFile "$steps\wrong.ps1" | Should -Be "$steps\wrong.ps1"
        } finally {
            foreach ($s in $WarmUp.Shells) { $s.Runspace.Dispose(); $s.Dispose() }
            Remove-Item -LiteralPath "$steps\ahead.ps1", "$steps\wrong.ps1"
        }
    }
    It 'update.ps1 has every file in lib\helpers and lib\report read ahead' {
        $text = Get-Content (Join-Path $RepoRoot 'update.ps1') -Raw
        foreach ($f in Get-ChildItem "$RepoRoot\lib\helpers", "$RepoRoot\lib\report" -Filter '*.ps1') { $text | Should -BeLike "*'$($f.BaseName)'*" }
    }
    It 'reads your own steps as Windows PowerShell does, and names one with a mistake' {
        $e = [string][char]0xE9
        Set-Script '1.ps1' "@{ Name = 'Caf$e'; Run = { 1 } }" ([Text.Encoding]::UTF8)      # with a mark that says UTF-8
        Set-Script '2.ps1' "@{ Name = 'Bar$e'; Run = { 1 } }" ([Text.Encoding]::Default)   # Windows' own code page
        Set-Script '3.ps1' "@{ Name = 'Broken'; Run = { 1 }"
        $said = @(Get-StepDefinitions $steps 6>&1)
        @($said | Where-Object { $_ -is [hashtable] } | ForEach-Object Name) | Should -Be @("Caf$e", "Bar$e")
        @($said | Where-Object { $_ -isnot [hashtable] }) -join '' | Should -BeLike "own steps\3.ps1 couldn't be loaded: *"
    }
}

Describe 'Step files' {
    It 'load' { $AllSteps.Count | Should -BeGreaterOrEqual 20 }
    It 'have unique names' {
        $names = @($AllSteps | ForEach-Object Name)
        @($names | Select-Object -Unique).Count | Should -Be $names.Count
    }
    It 'start with the self-update and the restore point, and end with disk cleanup' {
        $AllSteps[0].Name | Should -Be 'Self-update'
        $AllSteps[1].Name | Should -Be 'Restore point'
        $AllSteps[-1].Name | Should -Be 'Disk cleanup'
    }
    It 'back up drivers before Windows Update' {
        $names = @($AllSteps | ForEach-Object Name)
        $names.IndexOf('Driver backup') | Should -BeLessThan $names.IndexOf('Windows Update')
    }
    It 'can set their own time limit' { Get-StepTimeout (Get-TestStep 'Windows Update') | Should -Be 180 }
    It 'only have scriptblocks as Check' {
        $AllSteps | Where-Object { $_.ContainsKey('Check') -and $_.Check -isnot [scriptblock] } | Should -BeNullOrEmpty
    }
}

Describe 'Step selection' {
    BeforeEach { $Run.Only = @(); $Run.Skip = @() }
    AfterAll { $Run.Only = @(); $Run.Skip = @() }

    It '-Only pip selects pip (Python 3.15)' { $Run.Only = @('pip'); Test-StepSelected 'pip (Python 3.15)' | Should -BeTrue }
    It '-Only pip leaves out winget apps' { $Run.Only = @('pip'); Test-StepSelected 'winget apps' | Should -BeFalse }
    It '-Skip 3.12 leaves out pip (Python 3.12)' { $Run.Skip = @('3.12'); Test-StepSelected 'pip (Python 3.12)' | Should -BeFalse }
    It 'DisabledSteps leaves a step out' {
        $Run.Settings.DisabledSteps = @('docker')
        try { Test-StepSelected 'Docker cleanup' | Should -BeFalse } finally { $Run.Settings.DisabledSteps = @() }
    }
    It '"-Only a,b" is split on commas' { (Split-StepPatterns @('winget, pip', 'docker')).Count | Should -Be 3 }
    It 'a missing tool leaves a step out' {
        Get-StepSkipReason @{ Name = 'x'; Requires = 'no-such-tool-xyz'; Run = {} } | Should -BeLike '*not installed'
    }
    It 'When = false leaves a step out' {
        Get-StepSkipReason @{ Name = 'x'; When = { $false }; Run = {} } | Should -BeLike '*settings'
    }
    It 'a heavy step waits for a run on the charger' {
        $Run.OnBattery = $true
        try {
            Get-StepSkipReason @{ Name = 'x'; Heavy = $true; Run = {} } | Should -BeLike 'on battery*'
            Get-StepSkipReason @{ Name = 'x'; Run = {} } | Should -BeNullOrEmpty
            $Run.Settings.LightRunOnBattery = $false
            Get-StepSkipReason @{ Name = 'x'; Heavy = $true; Run = {} } | Should -BeNullOrEmpty
        } finally { $Run.OnBattery = $false; $Run.Settings.LightRunOnBattery = $true }
    }
    It 'the heavy steps are marked' {
        foreach ($n in 'Defender scan', 'Duplicate files', 'System file check') { (Get-TestStep $n).Heavy | Should -BeTrue }
    }
}

Describe 'Running steps' {
    BeforeAll {
        $Run.Settings.StepTimeouts = @{ 'Hang' = 0.1 }
        $quiet = { param($s) Invoke-Step $s 6>&1 | Out-Null }
        & $quiet @{ Name = 'Ok';    Run = { 'hello'; cmd /c 'exit 0'; Set-StepNote 'did a thing' } }
        & $quiet @{ Name = 'Warn';  Run = { Write-Warning 'odd' } }
        & $quiet @{ Name = 'ScriptError'; Run = { $x = 'a' -replace '\', '/'; Set-StepNote 'went on' } }
        & $quiet @{ Name = 'Deprecated'; Run = { '(node:3180) [DEP0169] DeprecationWarning: url.parse() is old'; '(Use `Code --trace-deprecation ...` to show where the warning was created)' } }
        & $quiet @{ Name = 'Stderr'; Run = { cmd /c 'echo (node:1) [DEP0169] DeprecationWarning: old 1>&2'; 'No extension to update' } }
        & $quiet @{ Name = 'Exit';  Run = { cmd /c 'exit 3' } }
        & $quiet @{ Name = 'Throw'; Run = { throw 'boom' } }
        & $quiet @{ Name = 'Vars';  Variables = @{ X = 42 }; Run = { if ($X -ne 42 -or -not $Settings -or -not $LogRoot -or -not (Test-Tool cmd)) { throw 'missing' } } }
        & $quiet @{ Name = 'Hang';  Run = { ping -n 60 127.0.0.1 | Out-Null } }
        & $quiet @{ Name = 'Measure'; Run = { Set-StepTrend 'Drive wear %' 'SSD | one' 3.5; 'not a measurement' } }
    }

    It 'a normal step is OK and keeps its note' {
        $Run.Results['Ok'] | Should -Be 'OK'
        $Run.Notes['Ok'] | Should -Be 'did a thing'
    }
    It "a step's measurements are recorded, and not shown as output" {
        $t = @($Run.Trends | Where-Object Measure -eq 'Drive wear %')
        $t.Count | Should -Be 1
        $t[0].Item | Should -Be 'SSD / one'
        $t[0].Value | Should -Be '3.5'
        Get-Content -LiteralPath (Get-LogFile 'Measure') -Raw | Should -Not -Match '##trend'
    }
    It 'a warning makes the step yellow' { $Run.Results['Warn'] | Should -Be 'OK (warnings)' }
    It "an error in the step's script makes the step yellow, and is shown" {
        $Run.Results['ScriptError'] | Should -Be 'OK (warnings)'
        $Run.Notes['ScriptError'] | Should -Be 'went on'
        ($Run.Output['ScriptError'] -join "`n") | Should -Match 'regular expression pattern'
        ($Run.Output['ScriptError'] -join "`n") | Should -Not -Match '##error'
    }
    It 'a Node.js deprecation notice is not a warning' { $Run.Results['Deprecated'] | Should -Be 'OK' }
    It "a program's stderr is shown as plain lines, without PowerShell's error details" {
        $Run.Results['Stderr'] | Should -Be 'OK'
        $Run.Output['Stderr'] | Should -Be @('(node:1) [DEP0169] DeprecationWarning: old ', 'No extension to update')
    }
    It 'a non-zero exit code fails the step' { $Run.Results['Exit'] | Should -Be 'FAILED (exit code 3)' }
    It 'an error fails the step with its message' { $Run.Results['Throw'] | Should -Be 'FAILED (boom)' }
    It 'steps see their Variables, $Settings, $LogRoot and the helpers' { $Run.Results['Vars'] | Should -Be 'OK' }
    It 'a step that hangs is stopped at its time limit' { $Run.Results['Hang'] | Should -BeLike 'FAILED (timed out*' }
    It "the hung step's program is killed" { Get-Process ping -ErrorAction SilentlyContinue | Should -BeNullOrEmpty }
    It 'how long each step took is recorded' { $Run.Minutes.Keys | Should -Contain 'Ok' }
    It 'step output is written to its log' { Get-Content (Get-LogFile 'Ok') | Should -Contain 'hello' }
    It 'step output is kept for the report' { $Run.Output['Ok'] | Should -Be @('hello') }
}

Describe 'Checks side by side' {
    BeforeAll {
        $Run.Settings.StepTimeouts = @{ 'G-Hang' = 0.05 }
        $Run.Settings.NetworkRetryDelaySeconds = 0
        $flaky = Join-Path $TestTemp 'G-Net.count'
        Remove-Item $flaky -ErrorAction SilentlyContinue
        $started = New-Object System.Collections.ArrayList
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $shown = @(Invoke-StepGroup @(
            @{ Name = 'G-One'; Run = { Start-Sleep 2; 'one says hi'; Set-StepNote 'one done' } }
            @{ Name = 'G-Two'; Run = { Start-Sleep 2; Write-Warning 'two is odd'; Set-StepTrend 'Ping ms' '' 12 } }
            @{ Name = 'G-Three'; Run = { Start-Sleep 2; throw 'three broke' } }
            @{ Name = 'G-Hang'; Run = { Start-Sleep 60 } }
            @{ Name = 'G-Net'; Variables = @{ Counter = $flaky }
               Run = { $n = 1 + [int](Get-Content $Counter -ErrorAction SilentlyContinue); Set-Content $Counter $n; if ($n -eq 1) { throw 'getaddrinfo ENOTFOUND example.org' }; Set-StepNote 'net ok' } }
        ) 4 { param($s) [void]$started.Add($s.Name) } 6>&1 | ForEach-Object { "$_" })
        $watch.Stop()
    }
    AfterAll { $Run.Settings.StepTimeouts = @{}; $Run.Settings.NetworkRetryDelaySeconds = 60 }

    It 'runs them at the same time' { $watch.Elapsed.TotalSeconds | Should -BeLessThan 7 }
    It 'records their results as Invoke-Step does, in their order' {
        $names = @($Run.Results.Keys | Where-Object { $_ -like 'G-*' })
        $names | Should -Be @('G-One', 'G-Two', 'G-Three', 'G-Hang', 'G-Net')
        $Run.Results['G-One'] | Should -Be 'OK'
        $Run.Notes['G-One'] | Should -Be 'one done'
        $Run.Results['G-Two'] | Should -Be 'OK (warnings)'
        $Run.Results['G-Three'] | Should -Be 'FAILED (three broke)'
        $Run.Results['G-Hang'] | Should -BeLike 'FAILED (timed out*'
        @($Run.Trends | Where-Object Measure -eq 'Ping ms').Count | Should -BeGreaterThan 0
        $Run.Output['G-One'] | Should -Be @('one says hi')
        Get-Content (Get-LogFile 'G-One') | Should -Contain 'one says hi'
    }
    It "shows each one's output in one piece under its name" {
        $i = [array]::IndexOf($shown, '=== G-One ===')
        $i | Should -BeGreaterOrEqual 0
        $shown[$i + 1] | Should -Be 'one says hi'
        $shown[$i + 2] | Should -Be 'OK - one done'
    }
    It 'runs one that hit a network error again on its own' {
        [int](Get-Content $flaky) | Should -Be 2
        $Run.Results['G-Net'] | Should -Be 'OK'
        $Run.Notes['G-Net'] | Should -Be 'net ok'
    }
    It 'says when each started, for the progress' { @($started) | Should -Be @('G-One', 'G-Two', 'G-Three', 'G-Hang', 'G-Net') }
    It 'gives each check its own time, not the time of the whole group' {
        Invoke-StepGroup @(
            @{ Name = 'T-Quick'; Run = { } }
            @{ Name = 'T-Slow'; Run = { Start-Sleep 5 } }) 2 6>&1 | Out-Null
        $Run.Minutes['T-Quick'] | Should -Be 0
        $Run.Minutes['T-Slow'] | Should -Be 0.1
    }
    It 'stops them all when you ask, and leaves out those not started' {
        Request-RunStop $Run.LogRoot
        try {
            Invoke-StepGroup @(
                @{ Name = 'S-One'; Run = { Start-Sleep 60 } }
                @{ Name = 'S-Two'; Run = { Start-Sleep 60 } }
                @{ Name = 'S-Three'; Run = { Start-Sleep 60 } }) 2 6>&1 | Out-Null
        } finally { Clear-RunProgress }
        $Run.Results['S-One'] | Should -Be 'FAILED (stopped by you)'
        $Run.Results['S-Two'] | Should -Be 'FAILED (stopped by you)'
        $Run.Skipped['S-Three'] | Should -Be 'stopped by you'
    }
    It 'moves every side-by-side check up to the first one, so they run in one group' {
        $steps = @(@{ Name = 'a' }, @{ Name = 'p1'; Parallel = $true }, @{ Name = 'slow' }, @{ Name = 'p2'; Parallel = $true }, @{ Name = 'last' })
        @(Get-RunOrder $steps | ForEach-Object Name) | Should -Be @('a', 'p1', 'p2', 'slow', 'last')
        @(Get-RunOrder @(@{ Name = 'p'; Parallel = $true }, @{ Name = 'b' }) | ForEach-Object Name) | Should -Be @('p', 'b')
        @(Get-RunOrder @(@{ Name = 'a' }, @{ Name = 'b' }) | ForEach-Object Name) | Should -Be @('a', 'b')
        $real = @(Get-RunOrder @(Get-StepDefinitions (Join-Path $RepoRoot 'steps')))
        $names = @($real | ForEach-Object Name)
        $names[-1] | Should -Be 'Disk cleanup'
        $p = @(for ($i = 0; $i -lt $real.Count; $i++) { if ($real[$i].Parallel) { $i } })
        ($p[-1] - $p[0] + 1) | Should -Be $p.Count   # all next to each other
    }
    It 'marks only checks that change nothing as Parallel' {
        $parallel = @(Get-StepDefinitions (Join-Path $RepoRoot 'steps') | Where-Object { $_.Parallel })
        $parallel.Count | Should -BeGreaterThan 10
        foreach ($s in $parallel) { $s.File | Should -Match '^8\d\d-' }
        foreach ($s in $parallel) { $s.Heavy | Should -Not -BeTrue }
        @($parallel.Name) | Should -Not -Contain 'Old driver versions'
    }
}

Describe 'A PC that slept' {
    It "doesn't count the sleep towards a step's time limit" {
        $x = @{ TryStart = (Get-Date).AddHours(-3) }
        $clock = @{ At = (Get-Date).AddHours(-2.9) }   # asleep since six minutes after it started
        Update-StepClock $clock @($x)
        ((Get-Date) - $x.TryStart).TotalMinutes | Should -BeLessThan 7
        Update-StepClock $clock @($x)
        ((Get-Date) - $x.TryStart).TotalMinutes | Should -BeGreaterThan 5.9
    }
}

Describe 'Stopping a run' {
    It 'a stop request stops the step running now' {
        Request-RunStop $Run.LogRoot
        try {
            Test-StopRequested | Should -BeTrue
            Invoke-Step @{ Name = 'Stopped'; Run = { ping -n 60 127.0.0.1 | Out-Null } } 6>&1 | Out-Null
        } finally { Clear-RunProgress }
        $Run.Results['Stopped'] | Should -Be 'FAILED (stopped by you)'
        Get-Process ping -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
        Test-StopRequested | Should -BeFalse
    }
    It 'a stop request left from before can be cleared without touching the progress (check runs)' {
        Set-RunProgress 'winget apps' 5 26
        Request-RunStop $Run.LogRoot
        try {
            Clear-StopRequest
            Test-StopRequested | Should -BeFalse
            Get-RunProgress $Run.LogRoot | Should -Not -BeNullOrEmpty
        } finally { Clear-RunProgress }
    }
    It 'records which step is running, for the menu and the tray' {
        Set-RunProgress 'winget apps' 5 26
        $p = Get-RunProgress $Run.LogRoot
        $p.Step | Should -Be 'winget apps'
        $p.Number | Should -Be 5
        Format-RunProgress $p | Should -Be 'step 5 of 26, winget apps (just started)'
        Format-RunProgress $p ((Get-Date).AddMinutes(3)) | Should -BeLike 'step 5 of 26, winget apps (* min so far)'
        Clear-RunProgress
        Get-RunProgress $Run.LogRoot | Should -BeNullOrEmpty
    }
    It 'says where a run was cut off, from the progress it left' {
        try {
            Set-RunProgress 'winget apps' 5 26
            $text = Get-InterruptedRunWarning (Get-RunProgress $Run.LogRoot)
            $text | Should -BeLike "The run of $($Run.Started.ToString('yyyy-MM-dd HH:mm')) was cut off at step 5 of 26, winget apps (started *):*"
            $text | Should -Match 'power'
        } finally { Clear-RunProgress }
    }
}

Describe 'Warnings that come back' {
    BeforeAll {
        $savedStarted = $Run.Started; $savedResults = $Run.Results
        $memory = Join-Path $Run.LogRoot 'state\warnings-seen.json'
        function Clear-WarningMemory { Remove-Item -LiteralPath $memory -ErrorAction SilentlyContinue; foreach ($k in 'WarningsBefore', 'WarningsNow', 'WarningsOld') { $Run.Remove($k) } }
    }
    BeforeEach { Clear-WarningMemory; $Run.Results = [ordered]@{ Backups = 'OK (warnings)' } }
    AfterAll { Clear-WarningMemory; $Run.Started = $savedStarted; $Run.Results = $savedResults }
    It 'says since when a warning has been there, whatever numbers are in it' {
        $Run.Started = (Get-Date).AddDays(-3); Import-WarningMemory
        @(Add-WarningAges 'Backups' @('hello', 'WARNING: BIOS is 4 years old')) | Should -Be @('hello', 'WARNING: BIOS is 4 years old')
        Save-WarningMemory
        $since = $Run.Started.ToString('yyyy-MM-dd')
        $Run.Started = Get-Date; Import-WarningMemory
        @(Add-WarningAges 'Backups' @('WARNING: BIOS is 5 years old', 'WARNING: a new one')) |
            Should -Be @("WARNING: BIOS is 5 years old (still there since $since)", 'WARNING: a new one')
    }
    It 'forgets a warning that is gone, and keeps those of steps that did not run' {
        $Run.Started = (Get-Date).AddDays(-3); Import-WarningMemory
        $null = Add-WarningAges 'Backups' @('WARNING: no backups'); $null = Add-WarningAges 'Other' @('WARNING: x')
        $Run.Results = [ordered]@{ Backups = 'OK (warnings)'; Other = 'OK (warnings)' }; Save-WarningMemory
        $Run.Started = Get-Date; Import-WarningMemory
        $Run.Results = [ordered]@{ Backups = 'OK' }   # Other didn't run this time
        $null = Add-WarningAges 'Backups' @('all fine'); Save-WarningMemory
        Import-WarningMemory
        @(Add-WarningAges 'Other' @('WARNING: x'))[0] | Should -BeLike 'WARNING: x (still there since *)'
        @(Add-WarningAges 'Backups' @('WARNING: no backups'))[0] | Should -Be 'WARNING: no backups'
    }
    It "doesn't annotate the same day, harmless warnings, or a run that kept no memory" {
        Import-WarningMemory
        $null = Add-WarningAges 'Backups' @('WARNING: x'); Save-WarningMemory; Import-WarningMemory
        @(Add-WarningAges 'Backups' @('WARNING: x', 'WARNING: (node) DeprecationWarning: y')) | Should -Be @('WARNING: x', 'WARNING: (node) DeprecationWarning: y')
        Clear-WarningMemory
        @(Add-WarningAges 'Backups' @('WARNING: x')) | Should -Be @('WARNING: x')
    }
}

Describe 'Retrying after a network error' {
    BeforeAll {
        $Run.Settings.NetworkRetryDelaySeconds = 0
        $quiet = { param($s) Invoke-Step $s 6>&1 | Out-Null }
        # Fails with $Message on the first try (counted in a file - steps run in their own runspace),
        # then succeeds.
        function New-FlakyStep([string]$Name, [string]$Message) {
            $counter = Join-Path $TestTemp "$Name.count"
            Remove-Item $counter -ErrorAction SilentlyContinue
            @{
                Name      = $Name
                Variables = @{ Counter = $counter; Message = $Message }
                Run       = {
                    $n = 1 + [int](Get-Content $Counter -ErrorAction SilentlyContinue)
                    Set-Content $Counter $n
                    if ($n -eq 1) { Write-Host $Message; throw 'failed' }
                    Set-StepNote 'updated'
                }
            }
        }
        function Get-Tries([string]$Name) { [int](Get-Content (Join-Path $TestTemp "$Name.count")) }
    }
    AfterAll { $Run.Settings.RetryOnNetworkError = $true; $Run.Settings.NetworkRetryDelaySeconds = 60 }

    It 'tries once more after a network error, and says so' {
        & $quiet (New-FlakyStep 'Net' 'Failed to connect: The operation timed out (0x80072EE2)')
        Get-Tries 'Net' | Should -Be 2
        $Run.Results['Net'] | Should -Be 'OK'
        $Run.Notes['Net'] | Should -Be 'updated (worked on the second try)'
        Get-Content (Get-LogFile 'Net') | Where-Object { $_ -like '*network problem*' } | Should -Not -BeNullOrEmpty
    }
    It "doesn't retry other failures" {
        & $quiet (New-FlakyStep 'Other' 'Package not found')
        Get-Tries 'Other' | Should -Be 1
        $Run.Results['Other'] | Should -Be 'FAILED (failed)'
    }
    It 'gives up after the second try' {
        $counter = Join-Path $TestTemp 'Always.count'
        & $quiet @{ Name = 'Always'; Variables = @{ Counter = $counter }
                    Run = { Set-Content $Counter (1 + [int](Get-Content $Counter -ErrorAction SilentlyContinue)); throw 'getaddrinfo ENOTFOUND registry.npmjs.org' } }
        Get-Tries 'Always' | Should -Be 2
        $Run.Results['Always'] | Should -BeLike 'FAILED (getaddrinfo*'
    }
    It "doesn't retry when RetryOnNetworkError is off" {
        $Run.Settings.RetryOnNetworkError = $false
        & $quiet (New-FlakyStep 'Off' 'ETIMEDOUT')
        Get-Tries 'Off' | Should -Be 1
        $Run.Settings.RetryOnNetworkError = $true
    }
    It 'finds steps that failed the same way in their last 3 runs' {
        $rows = @(
            foreach ($r in '2026-12-01 03:00', '2026-12-02 03:00', '2026-12-03 03:00') {
                [pscustomobject]@{ Run = $r; Step = 'npm'; Status = 'FAILED (exit code 1)' }
                [pscustomobject]@{ Run = $r; Step = 'pip'; Status = $(if ($r -like '*-02 *') { 'FAILED (exit code 2)' } else { 'FAILED (exit code 1)' }) }
                [pscustomobject]@{ Run = $r; Step = 'Stopped'; Status = 'FAILED (stopped by you)' }
            }
            [pscustomobject]@{ Run = '2026-11-30 03:00'; Step = 'npm'; Status = 'FAILED (exit code 1)' }
            [pscustomobject]@{ Run = '2026-12-03 03:00'; Step = 'winget'; Status = 'OK' })
        $found = Get-RepeatedFailures $rows
        @($found.Keys) | Should -Be @('npm')
        $found['npm'].Count | Should -Be 4
        $found['npm'].Status | Should -Be 'FAILED (exit code 1)'
        (Get-RepeatedFailures @()).Count | Should -Be 0
    }
    It 'gives a step that keeps failing no second try, and points at the cause' {
        $counter = Join-Path $TestTemp 'Stuck.count'
        Remove-Item $counter -ErrorAction SilentlyContinue
        $Run.Repeated = @{ Stuck = @{ Status = 'FAILED (getaddrinfo ENOTFOUND example.org)'; Count = 3 } }
        try {
            & $quiet @{ Name = 'Stuck'; Variables = @{ Counter = $counter }
                        Run = { Set-Content $Counter (1 + [int](Get-Content $Counter -ErrorAction SilentlyContinue)); Write-Host 'error: proxy refused'; throw 'getaddrinfo ENOTFOUND example.org' } }
        } finally { $Run.Repeated = @{} }
        Get-Tries 'Stuck' | Should -Be 1
        $Run.Stuck['Stuck'].Count | Should -Be 4
        $w = @(Get-StuckWarnings $Run.Stuck)
        $w[0] | Should -BeLike 'Stuck has failed the same way 4 runs in a row*most likely: error: proxy refused.*'
        Get-FailureCause @('ok', 'ERROR: Access is denied.', 'done') 'FAILED (exit code 5)' | Should -Be 'ERROR: Access is denied.'
        Get-FailureCause @('ok') 'FAILED (exit code 5)' | Should -Be 'exit code 5'
    }
    It 'recognises <Show>' -ForEach @(
        @{ Show = 'winget';         Line = 'InternetOpenUrl() failed. 0x80072efd : unknown error' }
        @{ Show = 'Windows Update'; Line = 'Exception from HRESULT: 0x8024402C' }
        @{ Show = 'pip';            Line = "WARNING: Retrying (Retry(total=0)) after connection broken by 'NewConnectionError'" }
        @{ Show = 'npm';            Line = 'npm error code ECONNRESET' }
        @{ Show = 'a gateway error'; Line = 'The remote server returned an error: (503) Server Unavailable.' }
        @{ Show = 'DNS';            Line = 'The remote name could not be resolved: ''aka.ms''' }
    ) { Test-NetworkFailure @($Line) | Should -BeTrue }
    It 'ignores <Show>' -ForEach @(
        @{ Show = 'a missing package'; Line = 'No package found matching input criteria.' }
        @{ Show = 'an exit code';      Line = 'exit code 1' }
        @{ Show = 'a version number';  Line = 'Version 1.5030.2' }
    ) { Test-NetworkFailure @($Line) | Should -BeFalse }
}

Describe 'Check mode' {
    It 'a step without Check has nothing to run' {
        ConvertTo-CheckStep @{ Name = 'x'; Run = { 'run' } } | Should -BeNullOrEmpty
    }
    It 'a step with Check runs it in place of Run' {
        $c = ConvertTo-CheckStep @{ Name = 'x'; Timeout = 5; Run = { 'run' }; Check = { 'check' } }
        & $c.Run | Should -Be 'check'
        $c.Name | Should -Be 'x'
        $c.Timeout | Should -Be 5
    }
    It 'the steps that install the most can all check first' {
        foreach ($n in 'Windows Update', 'winget apps', 'PowerShell modules', 'npm global packages', 'Node.js') {
            (Get-TestStep $n).Check | Should -BeOfType [scriptblock] -Because "$n should have a Check"
        }
    }
}
