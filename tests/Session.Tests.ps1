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
            $t.Action.Execute | Should -Be 'powershell.exe'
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
        }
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
        Mock Get-ScheduledTask { $null }
        Get-UpdateTaskStatus | Should -BeLike 'Not scheduled*'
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
