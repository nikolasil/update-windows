# The tray icon and the shortcuts (lib\Tray.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-Type -AssemblyName System.Drawing
    function New-Rows([string[]]$Statuses) { $Statuses | ForEach-Object { [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = "s$(Get-Random)"; Status = $_ } } }
}
AfterAll { Remove-TestFolder }

Describe 'Tray status' {
    It '<Color> for <Case>' -ForEach @(
        @{ Case = 'no runs'; Statuses = @(); Running = $false; Color = 'gray' }
        @{ Case = 'all OK'; Statuses = @('OK', 'OK'); Running = $false; Color = 'green' }
        @{ Case = 'warnings'; Statuses = @('OK', 'OK (warnings)'); Running = $false; Color = 'yellow' }
        @{ Case = 'a failed step'; Statuses = @('OK (warnings)', 'FAILED (x)'); Running = $false; Color = 'red' }
        @{ Case = 'a run going on'; Statuses = @('FAILED (x)'); Running = $true; Color = 'blue' }
    ) {
        (Get-TrayStatus @(New-Rows $Statuses) $Running).Color | Should -Be $Color
    }
    It 'only the last run counts' {
        $rows = @([pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'a'; Status = 'FAILED (x)' }) + @(New-Rows 'OK')
        $s = Get-TrayStatus $rows $false
        $s.Color | Should -Be 'green'
        $s.Text | Should -Be "Update Windows`nLast run 2026-12-02 03:00`nall OK"
    }
    It 'shows which step a run is on' {
        $s = Get-TrayStatus @() $true ([pscustomobject]@{ Step = 'winget apps'; Number = 5; Total = 26 })
        $s.Color | Should -Be 'blue'
        $s.Text | Should -Be "Update Windows: running`nStep 5 of 26`nwinget apps"
        (Get-TrayStatus @() $true ([pscustomobject]@{ Step = 'x' * 80; Number = 5; Total = 26 })).Text.Length | Should -BeLessOrEqual 63
    }
    It 'keeps the tooltip within 63 characters' {
        (Get-TrayStatus @(New-Rows (@('FAILED (x)') * 3)) $false).Text.Length | Should -BeLessOrEqual 63
        (Get-TrayStatus @(New-Rows (@('FAILED (x)') * 12 + @('OK (warnings)') * 12)) $false $null 100).Text.Length | Should -BeLessOrEqual 63
    }
    It 'shows the health score' {
        (Get-TrayStatus @(New-Rows 'OK') $false $null 87).Text | Should -Be "PC health 87/100`nLast run 2026-12-02 03:00`nall OK"
    }
    It 'ends a tooltip that is too long with dots' {
        Limit-TrayText ('x' * 63) | Should -Be ('x' * 63)
        Limit-TrayText ('x' * 64) | Should -Be (('x' * 60) + '...')
    }
    It 'draws an icon for each status, at each size, for a <Taskbar> taskbar' -ForEach @(@{ Taskbar = 'dark'; Dark = $true }, @{ Taskbar = 'light'; Dark = $false }) {
        foreach ($size in 16, 20, 24, 32) {
            $shapes = foreach ($c in 'green', 'yellow', 'red', 'blue', 'gray') {
                $icon = New-StatusIcon $c $size -Dark:$Dark
                $icon | Should -BeOfType [Drawing.Icon]
                $icon.Width | Should -Be $size
                $bmp = $icon.ToBitmap()
                # Which pixels are filled: the shape without its colour.
                -join $(for ($y = 0; $y -lt $size; $y++) { for ($x = 0; $x -lt $size; $x++) { [int]($bmp.GetPixel($x, $y).A -gt 127) } })
                $bmp.Dispose(); $icon.Dispose()
            }
            @($shapes | Select-Object -Unique).Count | Should -Be 5
        }
    }
    It 'sees a run going on while it holds the lock' {
        # A lock of its own: a real run may be going on while the tests run.
        $name = "Local\UpdateWindowsTest-$(Get-Random)"
        Test-RunInProgress $name | Should -BeFalse
        $lock = New-Object Threading.Mutex($true, $name)
        try { Test-RunInProgress $name | Should -BeTrue } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        Test-RunInProgress $name | Should -BeFalse
    }
}

Describe 'The schedule the tray shows' {
    It 'says off when there is no such task' {
        $s = Get-TraySchedule "No such task $(Get-Random)"
        $s.On | Should -BeFalse
        $s.On | Should -Not -BeNullOrEmpty
        $s.Next | Should -BeNullOrEmpty
    }
}

Describe 'Tray panel' {
    BeforeAll {
        function New-PanelData([hashtable]$With = @{}) {
            $d = @{ Running = $false; Progress = $null; Stopping = $false; Health = 93; Schedule = @{ On = $true; Next = (Get-Date).Date.AddDays(1).AddHours(3) }; Report = $true; HistoryPage = $true; Admin = $false; SignIn = $true
                    Dashboard = @{ LastRun = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); LastResult = '1 with warnings'; Problems = @([pscustomobject]@{ Step = 'Backups'; Status = 'OK (warnings)'; Note = '' }) } }
            foreach ($k in $With.Keys) { $d[$k] = $With[$k] }
            $d
        }
        function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    }
    BeforeEach {
        $ui = New-TrayPanel -Dark:$false
        Set-TrayPanel $ui (New-PanelData)
        Mock Start-Process { }
        Mock Show-TrayTip { }
        Mock Write-WindowError { }
    }
    AfterEach { $ui.Done = $true; $ui.Window.Close() }

    It 'has everything the old menu had, under the names of the app' {
        foreach ($k in 'home', 'update', 'check', 'stop', 'report', 'history', 'AllReports', 'settings', 'Biggest', 'Duplicates', 'UnusedApps', 'Startup', 'OldDrivers', 'Logs', 'RestorePoints', 'close') { $ui.Buttons.Keys | Should -Contain $k }
        $titles = @(Get-MenuItems $false | ForEach-Object Title)
        foreach ($t in Get-TrayWindows) { $titles | Should -Contain $t.Label; $t.Icon | Should -BeGreaterThan 0; $t.Help | Should -Not -BeNullOrEmpty }
    }
    It 'says how the PC is, in the words of Home' {
        $ui.Headline.Text | Should -Be (Get-MenuHeadline (New-PanelData).Dashboard)
        $ui.Health.Text | Should -Be '93 out of 100'
        $ui.LastRun.Text | Should -BeLike 'yesterday at ??:??, 1 with warnings'
        $ui.NextRun.Text | Should -Be 'tomorrow at 03:00'
        $ui.Mark.Text | Should -Be ([string][char]0xE7BA)
        "$($ui.Start.Visibility) $($ui.Going.Visibility)" | Should -Be 'Visible Collapsed'
    }
    It 'explains each row, and says what asks for admin rights only when it does' {
        foreach ($h in $ui.Helps.Values) { $h.Text | Should -Not -BeNullOrEmpty }
        $ui.Helps['home'].Text | Should -BeLike '*admin rights*'
        $ui.StartNote.Text | Should -BeLike '*admin rights*'
        $ui.Helps['close'].Text | Should -Be 'Updates still run on schedule. Back at sign-in.'
        Set-TrayPanel $ui (New-PanelData @{ Admin = $true; SignIn = $false; Schedule = @{ On = $false; Next = $null } })
        foreach ($t in @($ui.Helps.Values | ForEach-Object Text) + $ui.StartNote.Text) { $t | Should -Not -BeLike '*admin*' }
        $ui.Helps['close'].Text | Should -Be ''
        $ui.NextRun.Text | Should -Be 'none, scheduled runs are off'
        Set-TrayPanel $ui (New-PanelData @{ Schedule = @{ On = $null; Next = $null } })
        $ui.NextRun.Text | Should -BeLike 'not known*'
    }
    It 'shows how far a run is, with the button to stop it instead of the ones that start one' {
        $p = [pscustomobject]@{ Step = 'winget apps'; Number = 7; Total = 41; StepStarted = (Get-Date).ToString('s') }
        Set-TrayPanel $ui (New-PanelData @{ Running = $true; Progress = $p })
        "$($ui.Start.Visibility) $($ui.Going.Visibility)" | Should -Be 'Collapsed Visible'
        $ui.Step.Text | Should -Be 'Step 7 of 41, winget apps (just started)'
        $ui.Progress.Value | Should -Be 7
        $ui.Progress.Maximum | Should -Be 41
        $ui.Buttons['stop'].IsEnabled | Should -BeTrue
        Set-TrayPanel $ui (New-PanelData @{ Running = $true; Stopping = $true })
        $ui.Buttons['stop'].IsEnabled | Should -BeFalse
        "$($ui.Progress.Visibility)" | Should -Be 'Hidden'
    }
    It 'says there are no runs yet, and turns off what has nothing to open' {
        Set-TrayPanel $ui (New-PanelData @{ Health = $null; Report = $false; HistoryPage = $false; Dashboard = @{ LastRun = $null; LastResult = 'no runs yet'; Problems = @() } })
        $ui.Headline.Text | Should -Be 'No runs yet'
        foreach ($k in 'report', 'history') { $ui.Buttons[$k].IsEnabled | Should -BeFalse; $ui.Helps[$k].Text | Should -BeLike '*yet: a run writes*' }
        $ui.Buttons['update'].IsEnabled | Should -BeTrue
    }
    It 'opens and closes the tools' {
        "$($ui.Tools.Visibility)" | Should -Be 'Collapsed'
        Invoke-Click $ui.Buttons['tools']
        "$($ui.Tools.Visibility)" | Should -Be 'Visible'
        Invoke-Click $ui.Buttons['tools']
        "$($ui.Tools.Visibility)" | Should -Be 'Collapsed'
        Should -Invoke Start-Process -Times 0 -Exactly
    }
    It 'starts <With> for <Key>' -ForEach @(
        @{ Key = 'update'; With = '-Window|Run' }
        @{ Key = 'check'; With = '-Window|Run|-Check' }
        @{ Key = 'progress'; With = '-Window|Progress' }
        @{ Key = 'settings'; With = '-Settings' }
        @{ Key = 'home'; With = '-Window|Dashboard' }
        @{ Key = 'AllReports'; With = '-Window|AllReports' }
        @{ Key = 'Logs'; With = '-Window|Logs' }
    ) {
        Mock Start-App { }
        Invoke-TrayAction $ui $Key $RepoRoot
        Should -Invoke Start-App -Times 1 -Exactly -ParameterFilter { ($Options -join '|') -eq $With }
    }
    It 'says so when a page is missing, and when something fails' {
        Mock Get-LastReportPath { $null }
        Invoke-TrayAction $ui 'report' $RepoRoot
        Should -Invoke Show-TrayTip -Times 1 -Exactly -ParameterFilter { $Text -eq 'No reports yet.' }
        Mock Start-Process { throw 'oops' }
        { Invoke-TrayAction $ui 'update' $RepoRoot } | Should -Not -Throw
        Should -Invoke Show-TrayTip -Times 1 -Exactly -ParameterFilter { $Text -eq "That didn't work: oops" }
        Should -Invoke Write-WindowError -Times 1 -Exactly
    }
    It 'asks before it stops a run' {
        Mock Test-RunInProgress { $true }
        Mock Request-RunStop { }
        Mock Show-Message { [Windows.Forms.DialogResult]::No }
        Invoke-TrayAction $ui 'stop' $RepoRoot
        Should -Invoke Request-RunStop -Times 0 -Exactly
        Mock Show-Message { [Windows.Forms.DialogResult]::Yes }
        Invoke-TrayAction $ui 'stop' $RepoRoot
        Should -Invoke Request-RunStop -Times 1 -Exactly
        Should -Invoke Show-TrayTip -Times 1 -Exactly
    }
    It 'takes Esc and the arrow keys, and leaves the others alone' {
        Invoke-TrayKey $ui 'Escape' | Should -BeTrue
        Invoke-TrayKey $ui 'Return' | Should -BeFalse
        Invoke-TrayKey $ui 'Tab' | Should -BeFalse
    }
    It 'reads what it shows, and the history only again when it changed' {
        Mock Get-RunHistory { @(New-Rows 'OK') }
        Mock Get-TraySchedule { @{ On = $false; Next = $null } }
        Mock Test-RunInProgress { $false }
        $cache = @{}
        $data = Get-TrayData $cache -Panel
        $data.Dashboard.LastResult | Should -Be 'all OK'
        $data.Report | Should -BeFalse
        { Set-TrayPanel $ui $data } | Should -Not -Throw
        [void](Get-TrayData $cache)
        Should -Invoke Get-RunHistory -Times 1 -Exactly
    }
    It 'has a plain menu for when it cannot be made' {
        Mock Invoke-TrayAction { }
        $menu = New-TrayMenu
        try {
            @($menu.Items | ForEach-Object Tag) | Should -Contain 'home'
            @($menu.Items | ForEach-Object Tag) | Should -Contain 'close'
            $menu.Items[0].PerformClick()
            Should -Invoke Invoke-TrayAction -Times 1 -Exactly -ParameterFilter { $Key -eq 'home' }
        } finally { $menu.Dispose() }
    }
}

Describe 'Where the tray panel goes' {
    BeforeAll { function New-Rect($X, $Y, $W, $H) { New-Object Drawing.Rectangle $X, $Y, $W, $H } }
    It 'is by the clock with the taskbar at the <Edge>' -ForEach @(
        @{ Edge = 'bottom'; Area = @(0, 0, 1920, 1032); Bar = @(0, 1032, 1920, 48); X = 1548; Y = 420 }
        @{ Edge = 'top'; Area = @(0, 48, 1920, 1032); Bar = @(0, 0, 1920, 48); X = 1548; Y = 60 }
        @{ Edge = 'left'; Area = @(62, 0, 1858, 1080); Bar = @(0, 0, 62, 1080); X = 74; Y = 468 }
        @{ Edge = 'right'; Area = @(0, 0, 1858, 1080); Bar = @(1858, 0, 62, 1080); X = 1486; Y = 468 }
        @{ Edge = 'bottom, hidden automatically'; Area = @(0, 0, 1920, 1080); Bar = @(0, 1032, 1920, 48); X = 1548; Y = 420 }
        @{ Edge = 'bottom of another screen'; Area = @(0, 0, 1920, 1032); Bar = @(-2560, 1392, 2560, 48); X = 1548; Y = 420 }
    ) {
        $p = Get-TrayPanelPlace (New-Rect 0 0 1920 1080) (New-Rect @Area) (New-Rect @Bar) 360 600
        "$($p.X) $($p.Y) $($p.Width) $($p.Height)" | Should -Be "$X $Y 360 600"
    }
    It 'counts the scaling, and stays inside a small screen' {
        # 1920x1080 at 150%: 1280x720 as WPF counts. The panel with the tools open is taller than that.
        $area = New-Rect 0 0 1920 1008
        $p = Get-TrayPanelPlace (New-Rect 0 0 1920 1080) $area (New-Rect 0 1008 1920 72) 360 884 1.5
        "$($p.X) $($p.Y) $($p.Width) $($p.Height)" | Should -Be '1362 18 540 972'
        $area.Contains((New-Rect $p.X $p.Y $p.Width $p.Height)) | Should -BeTrue
    }
    It 'is on the screen it was asked for on, also left of the main one' {
        $p = Get-TrayPanelPlace (New-Rect -1920 0 1920 1080) (New-Rect -1920 0 1920 1032) $null 360 600
        "$($p.X) $($p.Y)" | Should -Be '-372 420'
    }
}

Describe 'Shortcuts' {
    It 'go on the desktop and in the Startup folder' {
        $p = Get-ShortcutPaths
        $p.Desktop | Should -BeLike "$([Environment]::GetFolderPath('Desktop'))\Update Windows.lnk"
        $p.Tray | Should -BeLike "$([Environment]::GetFolderPath('Startup'))\Update Windows tray.lnk"
    }
    It 'are added and removed one at a time' {
        $dir = Join-Path $TestTemp "lnk-$(Get-Random)"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Mock Get-ShortcutPaths { @{ Desktop = Join-Path $dir 'd.lnk'; Tray = Join-Path $dir 't.lnk' } }
        Mock Start-Process { }
        Mock Write-Host { }
        $copy = Join-Path $dir 'copy'; New-Item -ItemType Directory -Force $copy | Out-Null
        Set-Shortcut 'Desktop' $copy
        Test-Shortcut 'Desktop' | Should -BeTrue
        Test-Shortcut 'Tray' | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
        Set-Shortcut 'Tray' $RepoRoot
        Test-Shortcut 'Tray' | Should -BeTrue
        Should -Invoke Start-Process -Times 1 -Exactly   # the tray icon starts right away
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-ShortcutPaths).Desktop)
        $lnk.TargetPath | Should -BeLike '*\powershell.exe'
        $lnk.Arguments | Should -BeLike "*-WindowStyle Hidden*$copy\update.ps1*-Window Dashboard"
        # With the launcher there (an update from 1.0.0), they start that; what isn't there isn't added.
        Set-Content (Join-Path $copy $LauncherName) 'x'
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'powershell.exe'; Arguments = "-File `"$copy\update.ps1`" -Unattended" }) } }
        Mock Set-ScheduledTask { }
        Remove-Item (Get-ShortcutPaths).Tray
        Update-OwnSetup $copy
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-ShortcutPaths).Desktop)
        $lnk.TargetPath | Should -Be (Join-Path $copy $LauncherName)
        Test-Shortcut 'Tray' | Should -BeFalse
        # Only what the schedule starts changes, not when, as whom, or whether it's on.
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Action.Execute -eq (Join-Path $copy $LauncherName) -and $Action.Arguments -eq '-Unattended' -and -not $Trigger -and -not $Principal }
        Set-Shortcut 'Tray' $copy -NoStart
        # Another copy's stay as they are.
        Update-OwnSetup (Join-Path $dir 'other')
        # Nor one that is right already.
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = (Join-Path $copy $LauncherName); Arguments = '-Unattended' }) } }
        Update-OwnSetup $copy
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly
        # An older version's schedule ended a run when the charger was unplugged.
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = (Join-Path $copy $LauncherName); Arguments = '-Unattended' }); Settings = (New-ScheduledTaskSettingsSet) } }
        Update-OwnSetup $copy
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Settings -and -not $Settings.StopIfGoingOnBatteries -and -not $Action }
        Set-Shortcut 'Desktop' $RepoRoot -Remove
        Test-Shortcut 'Desktop' | Should -BeFalse
        Test-Shortcut 'Tray' | Should -BeTrue
    }
    It 'the one an older installer put on every desktop counts, and goes too' {
        $dir = Join-Path $TestTemp "shared-$(Get-Random)"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Mock Get-ShortcutPaths { @{ Desktop = Join-Path $dir 'd.lnk'; Tray = Join-Path $dir 't.lnk'; Shared = Join-Path $dir 's.lnk' } }
        Mock Write-Host { }
        Test-Shortcut 'Desktop' | Should -BeFalse
        Set-Content (Join-Path $dir 's.lnk') 'x'
        Test-Shortcut 'Desktop' | Should -BeTrue
        Test-Shortcut 'Tray' | Should -BeFalse
        Set-Shortcut 'Desktop' $RepoRoot -Remove
        Test-Shortcut 'Desktop' | Should -BeFalse
    }
    It 'opens as you, also from an administrator''s window' {
        Mock Start-Process { }
        Mock Test-IsAdmin { $true }
        Open-AsUser 'C:\a b\t.lnk'
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'explorer.exe' -and "$ArgumentList" -eq '"C:\a b\t.lnk"' }
        Mock Test-IsAdmin { $false }
        Open-AsUser 'C:\a b\t.lnk'
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'C:\a b\t.lnk' }
    }
}
