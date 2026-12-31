# Checks before the run, relaunching as admin, scheduling, restarting, notifications.

# Mock bodies and stand-ins run in other scopes, so the state they share with the tests is global
# (and removed again afterwards); stand-ins declare the real commands' parameters without using them.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')

    # A PC in good shape; each test changes one thing.
    $fine = @{ Internet = $null; FreeGB = 100; HasBattery = $false; OnBattery = $false; BatteryPercent = 100
               Metered = $false; RestartPending = $false; UpdateServiceOff = $false; InstallerRunning = $false }
    function Test-With([hashtable]$Change = @{}, [hashtable]$SettingChange = @{}, [switch]$CheckOnly) {
        $state = $fine.Clone(); foreach ($k in $Change.Keys) { $state[$k] = $Change[$k] }
        $s = Get-DefaultSettings; foreach ($k in $SettingChange.Keys) { $s[$k] = $SettingChange[$k] }
        Test-Preflight $s $state -CheckOnly:$CheckOnly
    }
}
AfterAll { Remove-TestFolder }

Describe 'Checks before the run' {
    It 'a PC in good shape passes with no warnings' {
        $r = Test-With
        $r.Problems | Should -BeNullOrEmpty
        $r.Warnings | Should -BeNullOrEmpty
    }
    It 'no internet cancels the run' { (Test-With @{ Internet = 'timed out' }).Problems | Should -BeLike '*No internet*' }
    It 'a sign-in page cancels the run' { (Test-With @{ Internet = 'blocked' }).Problems | Should -BeLike '*blocked*' }
    It 'too little free space cancels the run and says so' {
        $r = Test-With @{ FreeGB = 2 }
        $r.Problems | Should -BeLike '*GB free*'
        $r.LowSpace | Should -BeTrue
    }
    It 'a low battery cancels the run' { (Test-With @{ HasBattery = $true; OnBattery = $true; BatteryPercent = 20 }).Problems | Should -BeLike '*Battery at 20%*' }
    It 'a full battery only warns' {
        $r = Test-With @{ HasBattery = $true; OnBattery = $true; BatteryPercent = 90 }
        $r.Problems | Should -BeNullOrEmpty
        $r.OnBattery | Should -BeTrue
        $r.Warnings[-1] | Should -BeLike 'On battery: the heavy checks*'
        (Test-With @{ HasBattery = $true; OnBattery = $true; BatteryPercent = 90 } @{ LightRunOnBattery = $false }).Warnings.Count | Should -Be 1
        $r.Warnings | Should -BeLike '*on battery*'
    }
    It 'RequireACPower cancels on battery' {
        (Test-With @{ HasBattery = $true; OnBattery = $true; BatteryPercent = 90 } @{ RequireACPower = $true }).Problems | Should -BeLike '*battery*'
    }
    It 'a metered connection cancels the run' { (Test-With @{ Metered = $true }).Problems | Should -BeLike '*metered*' }
    It 'AllowMeteredConnection turns that into a warning' {
        (Test-With @{ Metered = $true } @{ AllowMeteredConnection = $true }).Warnings | Should -BeLike '*metered*'
    }
    It 'a pending restart warns' { (Test-With @{ RestartPending = $true }).Warnings | Should -BeLike '*restart*' }
    It 'CancelIfRestartPending cancels instead' {
        (Test-With @{ RestartPending = $true } @{ CancelIfRestartPending = $true }).Problems | Should -BeLike '*restart*'
    }
    It 'a disabled Windows Update service and a running installer warn' {
        (Test-With @{ UpdateServiceOff = $true; InstallerRunning = $true }).Warnings | Should -HaveCount 2
    }
    It 'a cleanup by itself runs with a full disk, on battery and without internet' {
        $state = $fine.Clone(); $state.FreeGB = 1; $state.Internet = 'timed out'; $state.Metered = $true; $state.OnBattery = $true; $state.BatteryPercent = 5
        $r = Test-Preflight (Get-DefaultSettings) $state -CleanupOnly
        $r.Problems | Should -BeNullOrEmpty
        $r.LowSpace | Should -BeFalse
    }
    It 'gives a PC that just woke up time to connect' {
        Mock Start-Sleep { }
        $script:tries = 0
        Mock Invoke-WebRequest { $script:tries++; if ($script:tries -lt 3) { throw 'no such host' }; @{ Content = 'Microsoft Connect Test' } }
        (Get-PreflightState 5).Internet | Should -BeNullOrEmpty
        $script:tries | Should -Be 3
        $script:tries = -9
        (Get-PreflightState).Internet | Should -Be 'no such host'
        Should -Invoke Start-Sleep -Times 2 -Exactly
    }
    It 'a check (-Check) only needs the internet' {
        $r = Test-With @{ FreeGB = 1; Metered = $true; OnBattery = $true; BatteryPercent = 5 } -CheckOnly
        $r.Problems | Should -BeNullOrEmpty
        (Test-With @{ Internet = 'down' } -CheckOnly).Problems | Should -BeLike '*No internet*'
    }
}

Describe 'Relaunching as administrator' {
    It 'passes the same options on' {
        $a = Get-RelaunchArguments 'C:\x y\update.ps1' @{ Only = @('winget', 'pip'); Unattended = [switch]$true; Check = [switch]$false }
        $a | Should -Be '-NoProfile -ExecutionPolicy Bypass -File "C:\x y\update.ps1" -Only "winget,pip" -Unattended'
    }
    It 'hides the console of a menu window opened by itself' {
        Get-RelaunchArguments 'C:\u.ps1' @{ Window = 'Biggest' } | Should -Be '-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File "C:\u.ps1" -Window "Biggest"'
    }
}

Describe 'Unattended runs' {
    BeforeAll { Mock Read-Host { '' } }
    It 'never wait for Enter' {
        $Run.Unattended = $true
        Wait-ForUser 'x'
        Should -Invoke Read-Host -Times 0 -Exactly
    }
    It 'attended runs do wait' {
        $Run.Unattended = $false
        try { Wait-ForUser 'x' } finally { $Run.Unattended = $true }
        Should -Invoke Read-Host -Times 1 -Exactly
    }
}

Describe 'Scheduling' {
    BeforeAll {
        Mock Register-ScheduledTask { $global:registered = @{ TaskName = $TaskName; Action = $Action; Trigger = $Trigger; Principal = $Principal; Settings = $Settings } }
        Mock Unregister-ScheduledTask { }
    }
    AfterAll { Remove-Variable registered -Scope Global -ErrorAction SilentlyContinue }

    Context 'a new task' {
        BeforeAll {
            $s = Get-DefaultSettings; $s.ScheduleDays = @('Saturday', 'Wednesday'); $s.ScheduleTime = '04:30'
            Register-UpdateTask 'C:\tools\update-windows\update.ps1' $s
            $t = $global:registered
        }
        It 'has the right name' { $t.TaskName | Should -Be 'Update Windows (update-windows)' }
        It 'runs elevated, while signed in' {
            "$($t.Principal.RunLevel)" | Should -Be 'Highest'
            "$($t.Principal.LogonType)" | Should -Be 'Interactive'
        }
        It 'runs update.ps1 unattended, from its folder' {
            $t.Action.Execute | Should -BeLike '*\powershell.exe'
            $t.Action.Arguments | Should -BeLike '*-WindowStyle Hidden*'
            $t.Action.Arguments | Should -BeLike '*-File "C:\tools\update-windows\update.ps1" -Unattended'
            $t.Action.WorkingDirectory | Should -Be 'C:\tools\update-windows'
        }
        It 'runs weekly at the set time' {
            $t.Trigger.StartBoundary | Should -BeLike '*T04:30:00*'
            $t.Trigger.WeeksInterval | Should -Be 1
        }
        It 'wakes the PC, catches up missed runs and stays off battery' {
            $t.Settings.WakeToRun | Should -BeTrue
            $t.Settings.StartWhenAvailable | Should -BeTrue
            $t.Settings.DisallowStartIfOnBatteries | Should -BeTrue
            $t.Settings.StopIfGoingOnBatteries | Should -BeFalse   # it isn't cut off in the middle
        }
    }
    It 'gives the time in the form the schedule needs, whatever the region' {
        $was = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            foreach ($c in 'fi-FI', 'th-TH') {
                [Threading.Thread]::CurrentThread.CurrentCulture = $c
                Register-UpdateTask 'C:\tools\update-windows\update.ps1' (Get-DefaultSettings)
                $global:registered.Trigger.StartBoundary | Should -Match "^$([datetime]::UtcNow.Year)-\d\d-\d\dT03:00:00$"
            }
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $was }
    }
    It 'unscheduling a task that does not exist does nothing' {
        Mock Get-ScheduledTask { $null }
        Unregister-UpdateTask | Should -BeFalse
        Should -Invoke Unregister-ScheduledTask -Times 0 -Exactly
    }
    It 'unscheduling removes the task' {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = 'x' } }
        Unregister-UpdateTask | Should -BeTrue
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly
    }
    It 'says when nothing is scheduled' {
        Mock Get-UpdateTask { $null }
        Get-UpdateTaskStatus | Should -BeLike 'Not scheduled*'
    }
    It 'says when the task runs' {
        Mock Get-UpdateTask { @{ State = 'Ready'; Next = [datetime]'2026-12-06 03:00'; Last = [datetime]'2026-12-05 03:00'; Result = 0 } }
        Get-UpdateTaskStatus | Should -BeLike 'Scheduled: Ready, next run * 2026-12-06 03:00, last run 2026-12-05 03:00 (result 0)'
        Mock Get-UpdateTask { @{ State = 'Disabled'; Next = [datetime]'1899-12-30'; Last = [datetime]'1999-11-30'; Result = 267011 } }
        Get-UpdateTaskStatus | Should -Be 'Scheduled: Disabled'
    }
    It 'finds the task of any name, and none that is not there' {
        Get-UpdateTask "No such task $(Get-Random)" | Should -BeNullOrEmpty
    }
}

Describe 'Restarting after the run' {
    BeforeAll {
        Mock shutdown.exe { }
        Mock Read-Host { 'y' }
    }
    It 'does nothing when no restart is needed' {
        Invoke-RestartIfNeeded $false (Get-DefaultSettings) $false 6>$null
        Should -Invoke shutdown.exe -Times 0 -Exactly
    }
    It "'never' only says so" {
        $s = Get-DefaultSettings; $s.RestartWhenNeeded = 'never'
        Invoke-RestartIfNeeded $true $s $false 6>$null
        Should -Invoke shutdown.exe -Times 0 -Exactly
        Should -Invoke Read-Host -Times 0 -Exactly
    }
    It "'ask' asks, and restarts on yes" {
        $s = Get-DefaultSettings; $s.RestartWhenNeeded = 'ask'
        Invoke-RestartIfNeeded $true $s $false 6>$null
        Should -Invoke Read-Host -Times 1 -Exactly
        Should -Invoke shutdown.exe -Times 1 -Exactly -ParameterFilter { $args -contains '/r' }
    }
    It "'ask' doesn't restart on no" {
        Mock Read-Host { 'n' }
        $s = Get-DefaultSettings; $s.RestartWhenNeeded = 'ask'
        Invoke-RestartIfNeeded $true $s $false 6>$null
        Should -Invoke shutdown.exe -Times 0 -Exactly
    }
    It "'ask' doesn't ask in an unattended run" {
        $s = Get-DefaultSettings; $s.RestartWhenNeeded = 'ask'
        Invoke-RestartIfNeeded $true $s $true 6>$null
        Should -Invoke Read-Host -Times 0 -Exactly
        Should -Invoke shutdown.exe -Times 0 -Exactly
    }
    It "'auto' restarts after RestartDelayMinutes" {
        $s = Get-DefaultSettings; $s.RestartWhenNeeded = 'auto'; $s.RestartDelayMinutes = 15
        Invoke-RestartIfNeeded $true $s $true 6>$null
        Should -Invoke shutdown.exe -Times 1 -Exactly -ParameterFilter { $args -contains '/r' -and $args -contains 900 }
    }
}

Describe 'Notifications' {
    It 'clicking one opens the report' {
        $xml = [xml](New-ToastXml 'T & co' 'Body <b>' 'C:\some folder\report.html')
        $xml.toast.launch | Should -Be 'file:///C:/some%20folder/report.html'
        $xml.toast.actions.action.arguments | Should -Be $xml.toast.launch
    }
    It "the health alert's opens the dashboard" {
        $xml = [xml](New-ToastXml 'a' 'b' 'update-windows:dashboard' 'Open Update Windows')
        $xml.toast.launch | Should -Be 'update-windows:dashboard'
        $xml.toast.actions.action.content | Should -Be 'Open Update Windows'
        (ConvertFrom-UpdateLink $xml.toast.launch).Action | Should -Be 'dashboard'
    }
    It 'their text is escaped' { ([xml](New-ToastXml 'T & co' 'Body <b>' $null)).toast.visual.binding.text[0] | Should -Be 'T & co' }
    It 'one without a report has no click action' { ([xml](New-ToastXml 'a' 'b' $null)).toast.launch | Should -BeNullOrEmpty }
}

Describe 'Quiet hours' {
    It 'knows whether a time is in them, past midnight too' {
        Test-QuietHours '22:00-07:00' ([datetime]'2026-12-04 23:30') | Should -BeTrue
        Test-QuietHours '22:00-07:00' ([datetime]'2026-12-04 06:59') | Should -BeTrue
        Test-QuietHours '22:00-07:00' ([datetime]'2026-12-04 07:00') | Should -BeFalse
        Test-QuietHours '22:00-07:00' ([datetime]'2026-12-04 12:00') | Should -BeFalse
        Test-QuietHours '13:00-14:30' ([datetime]'2026-12-04 14:00') | Should -BeTrue
        Test-QuietHours '' ([datetime]'2026-12-04 23:30') | Should -BeFalse
    }
    It 'holds back the notifications of a scheduled run, not of one you started' {
        $now = Get-Date
        $range = "{0:HH:mm}-{1:HH:mm}" -f $now.AddMinutes(-30), $now.AddMinutes(30)
        $saved = $Run.Settings.QuietHours; $savedUrl = $Run.Settings.PushNotifyUrl; $savedU = $Run.Unattended
        try {
            $Run.Settings.QuietHours = $range; $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'
            $Run.Unattended = $true
            Test-NotificationsQuiet | Should -BeTrue
            (Show-Toast 'a' 'b' $null 6>&1 | Out-String) | Should -Match 'Quiet hours'
            Test-PushWanted $true | Should -BeFalse
            $Run.Unattended = $false
            Test-NotificationsQuiet | Should -BeFalse
            Test-PushWanted $true | Should -BeTrue
        } finally { $Run.Settings.QuietHours = $saved; $Run.Settings.PushNotifyUrl = $savedUrl; $Run.Unattended = $savedU }
    }
    It 'checks the setting' {
        Test-SettingValue 'QuietHours' '22:00-07:00' | Should -BeNullOrEmpty
        Test-SettingValue 'QuietHours' '' | Should -BeNullOrEmpty
        Test-SettingValue 'QuietHours' '10pm-7am' | Should -BeLike 'must look like*'
    }
}

Describe 'Console QuickEdit' {
    It 'turns QuickEdit off and back on, or does nothing without a console' {
        { Disable-QuickEdit; Restore-ConsoleInput } | Should -Not -Throw
        $script:savedConsoleMode | Should -BeNullOrEmpty
    }
}

Describe 'Clearing all runs' {
    It 'clears everything but the driver backups, the state and the suggestions seen' {
        $logs = Join-Path $TestTemp 'clear-test'
        foreach ($f in 'history.csv', 'History.html', 'trends.csv', 'suggestions-seen.txt') { Set-Content -LiteralPath (Join-Path (New-Item -ItemType Directory -Force -Path $logs) $f) -Value 'abc' }
        foreach ($d in 'Report', 'winget apps', 'Full run', 'Driver backups', 'state') { Set-Content -LiteralPath (Join-Path (New-Item -ItemType Directory -Force -Path (Join-Path $logs $d)) 'f.txt') -Value 'abcdef' }
        $items = @(Get-RunDataItems $logs)
        @($items.Name | Sort-Object) | Should -Be @(@('Full run', 'History.html', 'history.csv', 'Report', 'trends.csv', 'winget apps') | Sort-Object)
        Get-RunDataSize $items | Should -BeGreaterThan 20
        Get-RunDataItems (Join-Path $TestTemp 'nothing-here') | Should -BeNullOrEmpty
    }
}

Describe 'Zipping old logs' {
    BeforeAll {
        $logs = Join-Path $TestTemp 'zip-logs'
        foreach ($f in 'winget apps\2026-08\2026-08-02.log', 'winget apps\2026-08\2026-08-09.log', 'winget apps\2026-11\2026-11-02.log',
                       'Full run\2026-09\2026-09-01_030000.log', 'Report\2026-08\2026-08-02_030000.html', 'Odd step\2026-08\data.json') {
            $p = Join-Path $logs $f
            New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
            Set-Content -LiteralPath $p -Value "log $f" -Encoding UTF8
        }
        $zipped = @(Compress-OldLogs $logs 2 ([datetime]'2026-12-04'))
    }
    It 'zips the log months before last month, and removes their folders' {
        @($zipped | Sort-Object) | Should -Be @('Full run\2026-09', 'winget apps\2026-08')
        Join-Path $logs 'winget apps\2026-08.zip' | Should -Exist
        Join-Path $logs 'winget apps\2026-08' | Should -Not -Exist
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $a = [IO.Compression.ZipFile]::OpenRead((Join-Path $logs 'winget apps\2026-08.zip'))
        try { @($a.Entries | ForEach-Object Name | Sort-Object) | Should -Be @('2026-08-02.log', '2026-08-09.log') } finally { $a.Dispose() }
    }
    It 'leaves last month, reports and folders with other files as they are' {
        Join-Path $logs 'winget apps\2026-11\2026-11-02.log' | Should -Exist
        Join-Path $logs 'Report\2026-08\2026-08-02_030000.html' | Should -Exist
        Join-Path $logs 'Odd step\2026-08\data.json' | Should -Exist
    }
    It 'adds to the zip when a month comes back' {
        $p = Join-Path $logs 'winget apps\2026-08\2026-08-30.log'
        New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
        Set-Content -LiteralPath $p -Value 'late' -Encoding UTF8
        @(Compress-OldLogs $logs 2 ([datetime]'2026-12-04')) | Should -Be @('winget apps\2026-08')
        $a = [IO.Compression.ZipFile]::OpenRead((Join-Path $logs 'winget apps\2026-08.zip'))
        try { @($a.Entries).Count | Should -Be 3 } finally { $a.Dispose() }
    }
    It 'zips nothing when turned off' { @(Compress-OldLogs $logs 0) | Should -HaveCount 0 }
    It 'deletes zipped months older than LogRetentionMonths' {
        $was = $Run.LogRoot
        $Run.LogRoot = $logs
        try {
            Mock Get-Date { [datetime]'2027-03-01' } -ParameterFilter { -not $Format }
            Remove-OldLogs 6
            Join-Path $logs 'winget apps\2026-08.zip' | Should -Not -Exist
            Join-Path $logs 'Full run\2026-09.zip' | Should -Exist
        } finally { $Run.LogRoot = $was }
    }
}

Describe 'Doctor' {
    BeforeAll {
        $offline = { 'no route to host' }
        $online = { $null }
    }
    It 'checks winget, the internet, the schedule, settings, free space and the logs folder' {
        $checks = @(Get-DoctorChecks (Get-DefaultSettings) (Join-Path $TestTemp 'doctor-logs') @() $online)
        foreach ($c in 'Administrator', 'winget', 'Internet', 'Schedule', 'Settings', 'Free space', 'Logs folder', 'PowerShell') { @($checks | ForEach-Object Check) | Should -Contain $c }
        ($checks | Where-Object Check -eq 'Internet').Status | Should -Be 'ok'
        ($checks | Where-Object Check -eq 'Logs folder').Status | Should -Be 'ok'
    }
    It 'says what to fix' {
        $s = Get-DefaultSettings
        $s.MinFreeSpaceGB = 100000
        $checks = @(Get-DoctorChecks $s (Join-Path $TestTemp 'doctor-logs') @('settings.psd1: unknown setting X ignored.') $offline)
        ($checks | Where-Object Check -eq 'Internet').Detail | Should -BeLike "*can't reach winget's servers (no route to host)*"
        ($checks | Where-Object Check -eq 'Settings').Status | Should -Be 'warn'
        ($checks | Where-Object Check -eq 'Free space').Status | Should -Be 'fail'
    }
    It 'prints a line for each check' {
        $out = Show-DoctorReport @([pscustomobject]@{ Status = 'ok'; Check = 'winget'; Detail = 'v1' }, [pscustomobject]@{ Status = 'fail'; Check = 'Internet'; Detail = 'down' }) 6>&1
        "$out" | Should -BeLike '*OK *winget*v1*FIX *Internet*down*1 thing(s) to look at.*'
    }
}

Describe 'Removing it from this PC' {
    BeforeAll {
        $root = Join-Path $TestTemp 'uw-root'
        $script = Join-Path $root 'update.ps1'
        $desktop = Join-Path $TestTemp 'Update Windows.lnk'
        $startup = Join-Path $TestTemp 'Update Windows tray.lnk'
    }
    BeforeEach {
        function Set-TestShortcut([string]$Path, [string]$Options) { $l = (New-Object -ComObject WScript.Shell).CreateShortcut($Path); $l.TargetPath = 'powershell.exe'; $l.Arguments = $Options; $l.Save() }
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $TaskName; Actions = @([pscustomobject]@{ Execute = 'powershell.exe'; Arguments = "-File `"$script`" -Unattended" }) } }
        Mock Get-CimInstance {
            [pscustomobject]@{ ProcessId = 11; CommandLine = "powershell.exe -File `"$script`" -Tray" }
            [pscustomobject]@{ ProcessId = 12; CommandLine = "powershell.exe -File `"$script`" -Menu" }
            [pscustomobject]@{ ProcessId = 13; CommandLine = 'powershell.exe -File "C:\other\update.ps1" -Tray' }
            [pscustomobject]@{ ProcessId = $PID; CommandLine = "powershell.exe -File `"$script`" -MorningSummary" }
        }
        Mock Get-ShortcutPaths { @{ Desktop = $desktop; Tray = $startup } }
        Mock Get-ItemProperty { [pscustomobject]@{ '(default)' = "powershell.exe -File `"$script`" -Link `"%1`"" } }
        Mock Test-EventSource { $true }
        Set-TestShortcut $desktop "-File `"$script`" -Window Dashboard"
        Remove-Item -LiteralPath $startup -ErrorAction SilentlyContinue
    }

    It 'lists what this copy set up: the schedule, its tray icon, a shortcut, the links and the Event Log source' {
        $items = @(Get-UninstallItems $root)
        @($items | ForEach-Object Kind) | Should -Be @('Task', 'Process', 'Shortcut', 'Link', 'EventSource')
        ($items | Where-Object Kind -eq 'Process').Target | Should -Be 11
        ($items | Where-Object Kind -eq 'Shortcut').Target | Should -Be $desktop
    }
    It 'finds the icon by the clock, which is the program itself: only of this copy' {
        $exe = Join-Path $root $LauncherName
        Mock Get-CimInstance {
            [pscustomobject]@{ ProcessId = 21; Name = $LauncherName; ExecutablePath = $exe; CommandLine = "`"$exe`" -Tray" }
            [pscustomobject]@{ ProcessId = 22; Name = $LauncherName; ExecutablePath = $exe; CommandLine = "`"$exe`" -Unattended" }
            [pscustomobject]@{ ProcessId = 23; Name = $LauncherName; ExecutablePath = "C:\other\$LauncherName"; CommandLine = "`"C:\other\$LauncherName`" -Tray" }
            [pscustomobject]@{ ProcessId = 24; Name = $LauncherName; ExecutablePath = $exe; CommandLine = "`"$exe`"" }
            [pscustomobject]@{ ProcessId = 25; Name = 'powershell.exe'; CommandLine = "powershell.exe -File `"$root\update.ps1`" -Tray" }
            [pscustomobject]@{ ProcessId = 26; Name = $LauncherName; ExecutablePath = $exe; CommandLine = "`"$exe`" -MorningSummary" }
            [pscustomobject]@{ ProcessId = 27; Name = $LauncherName; ExecutablePath = $exe; CommandLine = "`"$exe`" -Window Logs" }
        }
        @(Get-ScriptProcesses (Join-Path $root 'update.ps1') | ForEach-Object ProcessId) | Should -Be @(21, 25, 26)
        @(Get-ScriptProcesses (Join-Path $root 'update.ps1') -Windows | ForEach-Object ProcessId) | Should -Be @(21, 22, 24, 25, 26, 27)
        $icons = @(Get-UninstallItems $root | Where-Object Kind -eq 'Process')
        @($icons | ForEach-Object Label) | Should -Be @('The tray icon (running now)', 'The tray icon (running now)', 'The morning summary, waiting for someone to be back (running now)')
    }
    It "leaves out another copy's links and what isn't there" {
        Mock Get-ItemProperty { [pscustomobject]@{ '(default)' = 'powershell.exe -File "C:\other\update.ps1" -Link "%1"' } }
        Mock Get-ScheduledTask { }
        Mock Test-EventSource { $false }
        Mock Get-CimInstance { }
        @(Get-UninstallItems $root | ForEach-Object Kind) | Should -Be @('Shortcut')
    }
    It "leaves another copy's schedule and shortcuts alone" {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $TaskName; Actions = @([pscustomobject]@{ Execute = 'powershell.exe'; Arguments = '-File "C:\other\update.ps1" -Unattended' }) } }
        Set-TestShortcut $desktop '-File "C:\other\update.ps1" -Window Dashboard'
        Set-TestShortcut $startup '-File "C:\other\update.ps1" -Tray'
        @(Get-UninstallItems $root | ForEach-Object Kind) | Should -Be @('Process', 'Link', 'EventSource')
        Remove-Item -LiteralPath $startup
    }
    It 'removes each kind, and says why when it could not' {
        Mock Unregister-UpdateTask { $true }
        Mock Stop-Process { throw 'Access is denied' }
        Mock Remove-EventLog { }
        Remove-UninstallItem ([pscustomobject]@{ Kind = 'Task'; Target = $TaskName }) | Should -BeNullOrEmpty
        Remove-UninstallItem ([pscustomobject]@{ Kind = 'Shortcut'; Target = $desktop }) | Should -BeNullOrEmpty
        $desktop | Should -Not -Exist
        Remove-UninstallItem ([pscustomobject]@{ Kind = 'EventSource'; Target = 'UpdateWindows' }) | Should -BeNullOrEmpty
        Remove-UninstallItem ([pscustomobject]@{ Kind = 'Process'; Target = 11 }) | Should -BeLike '*Access is denied*'
        Should -Invoke Unregister-UpdateTask -Times 1 -Exactly
        Should -Invoke Remove-EventLog -Times 1 -Exactly -ParameterFilter { $Source -eq 'UpdateWindows' }
    }
    Context 'uninstall.cmd' {
        BeforeEach {
            Mock Write-Host { }
            Mock Test-RunInProgress { $false }
            Mock Get-UninstallItems { [pscustomobject]@{ Kind = 'Task'; Label = 'The scheduled runs'; Target = 'x' } }
            Mock Remove-UninstallItem { }
            Mock Clear-RunData { 0 }
            $logs = Join-Path $TestTemp 'uw-logs'
            New-Item -ItemType Directory -Force -Path $logs | Out-Null
        }
        It 'removes nothing unless you say yes' {
            Mock Read-Host { 'n' }
            Invoke-Uninstall $root $logs
            Should -Invoke Remove-UninstallItem -Times 0 -Exactly
            Should -Invoke Clear-RunData -Times 0 -Exactly
        }
        It 'removes everything after a yes, and the logs only after a second yes' {
            Mock Read-Host { if ($Prompt -like 'Remove them*') { 'y' } else { 'n' } }
            Invoke-Uninstall $root $logs
            Should -Invoke Remove-UninstallItem -Times 1 -Exactly
            Should -Invoke Clear-RunData -Times 0 -Exactly
            Mock Read-Host { 'y' }
            Invoke-Uninstall $root $logs
            Should -Invoke Clear-RunData -Times 1 -Exactly
        }
        It 'does nothing while a run is going on' {
            Mock Test-RunInProgress { $true }
            Mock Read-Host { 'y' }
            Invoke-Uninstall $root $logs
            Should -Invoke Get-UninstallItems -Times 0 -Exactly
        }
    }
}

Describe 'Errors in the windows' {
    It "writes a timer's error, with where it happened, to window-errors.log" {
        try { $null[0] } catch { Write-WindowError 'Dashboard' $_ }
        $text = Get-Content -LiteralPath (Join-Path $Run.LogRoot 'window-errors.log') -Raw
        $text | Should -Match 'Dashboard: Cannot index into a null array'
        $text | Should -Match 'Session\.Tests\.ps1'
    }
    It 'never fails itself' {
        $saved = $Run.LogRoot
        try { $Run.LogRoot = 'Z:\no\such\folder\*'; { Write-WindowError 'x' 'y' } | Should -Not -Throw }
        finally { $Run.LogRoot = $saved }
    }
}
