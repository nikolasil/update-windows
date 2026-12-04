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
