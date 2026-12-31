# The morning summary of "Update Windows.exe" (launcher\MorningSummary.cs): its waiting, and its window (off the screen).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $Ui = [UpdateWindowsApp.Ui]; $Morning = [UpdateWindowsApp.MorningSummary]
    $Ui::OffScreen = $true
    $realIdle = $Morning::Idle; $realFull = $Morning::FullScreen; $realCall = $Morning::InCall; $wasStart = [UpdateWindowsApp.App]::Start
    # Another program that has this lock (a thread of its own: the same one could take it twice).
    function Start-ThreadedLock([string]$Name) {
        $shell = [PowerShell]::Create()
        [void]$shell.AddScript('param($n) $script:m = New-Object Threading.Mutex $false, $n; $m.WaitOne(0)').AddArgument($Name)
        $shell.Runspace = [RunspaceFactory]::CreateRunspace(); $shell.Runspace.ThreadOptions = 'ReuseThread'; $shell.Runspace.Open()
        $shell.Invoke()[0] | Should -BeTrue
        $shell
    }
    function Stop-ThreadedLock($Shell) { $Shell.Commands.Clear(); [void]$Shell.AddScript('$m.ReleaseMutex(); $m.Dispose()').Invoke(); $Shell.Runspace.Dispose(); $Shell.Dispose() }
    function Save-Summary([string]$Id, [string]$Title = 'T', [string[]]$Lines = @('a')) {
        New-Item -ItemType Directory -Force -Path (Split-Path (Get-MorningSummaryPath)) | Out-Null
        @{ Run = $Id; Title = $Title; Lines = $Lines; ReportPath = 'C:\r.html' } | ConvertTo-Json | Set-Content -LiteralPath (Get-MorningSummaryPath) -Encoding UTF8
    }
}
AfterAll { $Ui::OffScreen = $false; [UpdateWindowsApp.App]::Start = $wasStart; Remove-TestFolder }

Describe 'Waiting with the morning summary' {
    BeforeEach {
        # Its own folder: the settings are read from there.
        $folder = Join-Path $TestTemp "m$(Get-Random)"; New-Item -ItemType Directory -Force $folder | Out-Null
        Set-Content (Join-Path $folder 'settings.psd1') "@{ QuietHours = '22:00-07:00' }"
        Set-Content (Join-Path $folder 'VERSION') '1.0.0'
        $Run.LogRoot = Join-Path $folder 'update-logs'
        [UpdateWindowsApp.App]::Use($folder, $Run.LogRoot)
        $script:now = [datetime]'2026-12-28 09:00'; $script:idle = 0.2; $script:full = $false; $script:call = $false
        $script:slept = 0; $script:shown = @(); $script:onSleep = { }; $script:started = @()
        $Morning::Now = { $script:now }
        $Morning::Idle = { $script:idle }
        $Morning::FullScreen = { $script:full }
        $Morning::InCall = { $script:call }
        $Morning::Sleep = { param($Seconds) $script:slept++; $script:now = $script:now.AddSeconds($Seconds); & $script:onSleep; if ($script:slept -gt 60000) { throw 'it waits for ever' } }
        $Morning::ShowIt = { param($Title, $Lines, $Report) $script:shown += "$Title|$($Lines -join '|')|$Report" }
        [UpdateWindowsApp.App]::Start = [Action[string[]]]{ param($Options) $script:started += "$Options" }
    }
    AfterEach { Join-Path $Run.LogRoot 'window-errors.log' | Should -Not -Exist }

    It 'shows the saved summary once and removes it' {
        Save-Summary 'x' "It's $([char]0x395)" @('a', '', '  b: 1 -> 2')
        $Morning::Run() | Should -Be 0
        $script:shown | Should -Be @("It's $([char]0x395)|a||  b: 1 -> 2|C:\r.html")
        Get-MorningSummaryPath | Should -Not -Exist
        $Morning::Run() | Should -Be 0   # nothing saved: nothing to do
        $script:shown | Should -HaveCount 1
        $script:slept | Should -Be 0
    }
    It 'stops waiting once a newer run left its own summary, or it is gone' {
        Save-Summary 'x'
        $script:idle = 60
        $script:onSleep = { Save-Summary 'y' 'T2' }
        [void]$Morning::Run()
        $script:slept | Should -Be 1
        $script:shown | Should -BeNullOrEmpty
        Get-MorningSummaryPath | Should -Exist   # for the newer run's own
        $script:onSleep = { Remove-Item (Get-MorningSummaryPath) }
        [void]$Morning::Run()
        $script:slept | Should -Be 2
        $script:shown | Should -BeNullOrEmpty
    }
    It 'waits while <Case>' -ForEach @(
        @{ Case = 'nobody is there'; Set = { $script:idle = 5 }; Unset = { $script:idle = 0.5 } }
        @{ Case = 'Windows does not say'; Set = { $script:idle = $null }; Unset = { $script:idle = 0.5 } }
        @{ Case = 'a game or a presentation is in front'; Set = { $script:full = $true }; Unset = { $script:full = $false } }
        @{ Case = 'there is a call'; Set = { $script:call = $true }; Unset = { $script:call = $false } }
        @{ Case = 'it is quiet hours'; Set = { $script:now = [datetime]'2026-12-28 23:30' }; Unset = { $script:now = [datetime]'2026-12-29 07:00' } }
    ) {
        Save-Summary 'x'
        & $Set
        $script:onSleep = { if ($script:slept -eq 5) { & $Unset } }
        [void]$Morning::Run()
        $script:slept | Should -Be 5
        $script:shown | Should -HaveCount 1
    }
    It 'lets a microphone that stays marked as used count for two hours only, and gives up after 8 days' {
        Save-Summary 'x'
        $script:call = $true
        [void]$Morning::Run()
        $script:slept | Should -Be 360
        $script:shown | Should -HaveCount 1
        Save-Summary 'x'
        $script:idle = 99
        [void]$Morning::Run()
        $script:slept | Should -Be (360 + 8 * 24 * 180)
        $script:shown | Should -HaveCount 1
        Get-MorningSummaryPath | Should -Exist
    }
    It 'takes the quiet hours from the settings: <Case>' -ForEach @(
        @{ Case = 'your own'; Own = "@{ QuietHours = '08:00-10:00' }"; Waits = $true }
        @{ Case = 'none'; Own = "@{ QuietHours = '' }"; Waits = $false }
        @{ Case = 'a mistake: the ones of settings.psd1'; Own = "@{ QuietHours = '08:00-25:00' }"; Waits = $false }
        @{ Case = 'a file that cannot be read: the same'; Own = "@{ QuietHours = '08:00-10:00' "; Waits = $false }
    ) {
        Set-Content (Join-Path $folder 'settings.local.psd1') $Own
        Save-Summary 'x'
        [void]$Morning::Run()
        $script:slept -gt 0 | Should -Be $Waits
        $script:shown | Should -HaveCount 1
    }
    It 'knows the quiet hours as Test-QuietHours does' {
        foreach ($range in '22:00-07:00', '08:00-10:30', '9:00-9:00', '', 'x') {
            foreach ($at in '00:00', '06:59', '07:00', '08:00', '09:00', '10:30', '21:59', '22:00') { $Morning::Quiet($range, [datetime]"2026-12-28 $at") | Should -Be (Test-QuietHours $range ([datetime]"2026-12-28 $at")) -Because "$range at $at" }
        }
    }
    It 'goes on as the new version after an update of the program' {
        Save-Summary 'x'
        $script:idle = 60
        $script:onSleep = { Set-Content (Join-Path $folder 'VERSION') '1.1.0' }
        [void]$Morning::Run()
        $script:started | Should -Be @('-MorningSummary')
        $script:slept | Should -Be 1
        Get-MorningSummaryPath | Should -Exist
    }
    It 'is one left over for the icon to start again only while it is not too old' {
        $Morning::Left | Should -BeFalse
        Save-Summary 'x'
        $Morning::Left | Should -BeTrue
        (Get-Item (Get-MorningSummaryPath)).LastWriteTime = (Get-Date).AddDays(-9)
        $Morning::Left | Should -BeFalse
    }
    It 'waits once for a run, however often it is started' {
        Save-Summary 'one-1'
        $there = Start-ThreadedLock 'Local\UpdateWindowsSummary-one1'
        try { $Morning::Run() | Should -Be 0; $script:shown | Should -BeNullOrEmpty; Get-MorningSummaryPath | Should -Exist } finally { Stop-ThreadedLock $there }
        [void]$Morning::Run()
        $script:shown | Should -HaveCount 1
    }
    It 'tries again when its file is in use, and shows it anyway in the end' {
        Save-Summary 'x'
        $file = [IO.File]::Open((Get-MorningSummaryPath), 'Open', 'Read', 'Read')
        try { [void]$Morning::Run() } finally { $file.Dispose() }
        $script:slept | Should -Be 3
        $script:shown | Should -HaveCount 1
    }
    It 'asks Windows what the scripts ask' {
        [math]::Abs($realIdle.Invoke() - (Get-IdleMinutes)) | Should -BeLessThan 0.5
        $realFull.Invoke() | Should -Be ((Get-UserNotificationState) -in 2, 3, 4)
        $realCall.Invoke() | Should -Be ([bool](Get-AppUsingMicOrCamera))
    }
}

Describe 'Starting to wait with the morning summary' {
    BeforeEach { $Run.LogRoot = Join-Path $TestTemp 'request'; $Run.Unattended = $true; $Run.Settings.MorningSummary = 'always'; Mock Start-Process { }; Mock Write-Host { }; Mock Get-IdleMinutes { 45 } }
    It 'starts the program when the copy has a new enough one, and else a hidden PowerShell' {
        $copy = Join-Path $TestTemp 'a copy'
        Mock Test-TrayProgram { $true }
        Request-MorningSummary @{ Title = 'T'; Lines = @('a'); News = $true } $null (Join-Path $copy 'update.ps1')
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq (Join-Path $copy 'Update Windows.exe') -and "$ArgumentList" -eq '-MorningSummary' }
        Mock Test-TrayProgram { $false }
        Request-MorningSummary @{ Title = 'T'; Lines = @('a'); News = $true } $null (Join-Path $copy 'update.ps1')
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*\powershell.exe' -and "$ArgumentList" -like '*\a copy\update.ps1" -MorningSummary' }
    }
}

Describe 'The morning summary''s window' {
    It 'gives each line its look, and copies the text' {
        $report = Join-Path $TestTemp 'r.html'; Set-Content $report 'x'
        $lines = @('FAILED  pip: FAILED (x)', 'Warning  Backups', 'Restart the PC to finish installing the updates.', '', 'Updated (2):', '  Git: 1 -> 2', '  Viber: new -> 24.1', '  Zip: 2 -> removed')
        $s = New-Object UpdateWindowsApp.SummaryWindow 'Updates (Sun 03:00): 1 step failed', ([string[]]$lines), $report, $false
        $s.Window.Title | Should -Be 'Update Windows'
        $s.Head.Text | Should -Be 'Updates (Sun 03:00): 1 step failed'
        $s.Lead.Text | Should -Be 'This is what the scheduled run did. The next run tries again what failed; the report says why it did. The settings (Morning summary) can turn this message off.'
        $arrow = [char]0x2192
        $texts = @($s.Lines.Children | ForEach-Object { if ($_ -is [Windows.Controls.DockPanel]) { "$([int][char]$_.Children[0].Text) $($_.Children[1].Text)" } else { $_.Text } })
        $texts | Should -Be @("$(0xEA39) pip: failed (x)", "$(0xE7BA) Backups", "$(0xE777) Restart the PC to finish installing the updates.", 'Updated (2):', "Git: 1 $arrow 2", 'Viber 24.1 (new)', 'Zip 2 (removed)')
        [Windows.Automation.AutomationProperties]::GetName($s.Lines.Children[0].Children[1]) | Should -Be 'Failed: pip: failed (x)'
        $s.CopyText | Should -Be ((@('Updates (Sun 03:00): 1 step failed', '') + $lines) -join "`r`n")
        # The report opens as you, and the window goes.
        $was = [UpdateWindowsApp.App]::Open; $script:opened = @()
        [UpdateWindowsApp.App]::Open = { param($Path) $script:opened += $Path }
        try {
            $shown = $Ui::Show($s.Window, $null)
            $s.OpenButton.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
            [void](Wait-App $shown)
        } finally { [UpdateWindowsApp.App]::Open = $was }
        $script:opened | Should -Be @($report)
    }
    It 'has no button for a report that is not there' {
        $s = New-Object UpdateWindowsApp.SummaryWindow "Updates didn't run (Sun 03:00)", ([string[]]@('Only 3 GB free')), (Join-Path $TestTemp 'no.html'), $true
        $s.OpenButton | Should -BeNullOrEmpty
        $s.Lead.Text | Should -Be 'The settings (Morning summary) can turn this message off.'
        $s.CloseButton.IsCancel | Should -BeTrue
        $s.Window.Close()
    }
}
