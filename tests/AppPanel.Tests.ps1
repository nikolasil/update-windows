# The C# icon's panel and its question (launcher\Panel.cs), and the look they share with the windows (launcher\Theme.cs).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-Type -AssemblyName WindowsFormsIntegration
    Add-AppCode
    function New-Status([hashtable]$With = @{}) {
        $s = New-Object UpdateWindowsApp.Status
        $s.Health = 93; $s.ScheduleOn = $true; $s.NextRun = (Get-Date).Date.AddDays(1).AddHours(3); $s.SignIn = $true
        $s.LastRun = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); $s.LastResult = 'all OK'
        $s.Report = 'report.html'; $s.HistoryPage = 'History.html'
        foreach ($k in $With.Keys) { $s.$k = $With[$k] }
        $s
    }
    function New-Problems([string[]]$Status) {
        $all = New-Object 'System.Collections.Generic.List[UpdateWindowsApp.RunRow]'
        foreach ($x in $Status) { $r = New-Object UpdateWindowsApp.RunRow; $r.Step = 'A step'; $r.Status = $x; $all.Add($r) }
        , $all
    }
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    $Automation = [Windows.Automation.AutomationProperties]
}
AfterAll { Remove-TestFolder }

Describe 'Panel of the C# icon' {
    BeforeEach {
        $pressed = New-Object 'System.Collections.Generic.List[string]'
        $panel = New-Object UpdateWindowsApp.Panel $false, ([Action[string]]{ param($Key) $pressed.Add($Key) }.GetNewClosure())
        $panel.Fill((New-Status))
    }
    AfterEach { $panel.Close() }

    It 'has its rows in order, with the names and icons of the main window' {
        @($panel.Buttons.Keys) -join ' ' | Should -Be 'update check progress stop home report history AllReports settings tools Biggest Duplicates UnusedApps Startup OldDrivers Logs RestorePoints close'
        $items = @([UpdateWindowsApp.Menu]::Make($false, $false, $false, ''))
        foreach ($r in @([UpdateWindowsApp.Panel]::Rows | Where-Object { $_.Key -in 'report', 'history', 'AllReports' }) + [UpdateWindowsApp.Panel]::Tools) {
            $item = $items | Where-Object { "$($_.Action)" -eq $r.Key } | Select-Object -First 1
            $item | Should -Not -BeNullOrEmpty -Because $r.Key
            $Automation::GetName($panel.Buttons[$r.Key]) | Should -Be $item.Title
            "$($r.Title) $([int]$r.Icon)" | Should -Be "$($item.Title) $([int]$item.Icon)"
        }
    }
    It 'says how the PC is' {
        $s = New-Status
        $panel.Headline.Text | Should -Be ([UpdateWindowsApp.Words]::Headline($s))
        $panel.Health.Text | Should -Be '93 out of 100'
        $panel.LastRun.Text | Should -BeLike 'yesterday at ??:??, all OK'
        $panel.NextRun.Text | Should -Be 'tomorrow at 03:00'
        "$($panel.StartPart.Visibility) $($panel.GoingPart.Visibility)" | Should -Be 'Visible Collapsed'
        $panel.Fill((New-Status @{ LastRun = '2024-03-05 10:00' }))
        $panel.LastRun.Text | Should -Be '5 March 2024 at 10:00, all OK'
    }
    It 'shows the mark of <Case>' -ForEach @(
        @{ Case = 'all fine'; With = @{}; Icon = 0xEC61; Color = 'Good' }
        @{ Case = 'a warning'; With = @{ Problems = 'OK (warnings)' }; Icon = 0xE7BA; Color = 'Warning' }
        @{ Case = 'a failed step'; With = @{ Problems = 'OK (warnings)', 'FAILED (exit code 1)' }; Icon = 0xEA39; Color = 'Bad' }
        @{ Case = 'a run long ago'; With = @{ LastRun = '2024-03-05 10:00' }; Icon = 0xE7BA; Color = 'Warning' }
        @{ Case = 'security not checked'; With = @{ SecurityUnchecked = $true }; Icon = 0xE946; Color = 'Text2' }
        @{ Case = 'no runs yet'; With = @{ LastRun = [NullString]::Value }; Icon = 0xE946; Color = 'Text2' }
        @{ Case = 'a run going on'; With = @{ Running = $true; Problems = 'FAILED (exit code 1)' }; Icon = 0xE895; Color = 'Accent' }
    ) {
        $with = $With.Clone()
        if ($with.Problems) { $with.Problems = New-Problems $with.Problems }
        $panel.Fill((New-Status $with))
        [int][char]$panel.Mark.Text | Should -Be $Icon
        "$($panel.Mark.Foreground.Color)" | Should -Be "#FF$((Get-TestColor $Color -Dark:$false).Substring(1))"
    }
    It 'explains each row, and says that a run has Windows ask, only when it does' {
        foreach ($k in $panel.Helps.Keys) { $panel.Helps[$k].Text | Should -Not -BeNullOrEmpty; $Automation::GetHelpText($panel.Buttons[$k]) | Should -Be $panel.Helps[$k].Text }
        $panel.Helps['home'].Text | Should -Be 'Everything in one window'
        $panel.StartNote.Text | Should -BeLike '*Windows asks for permission first.'
        $panel.Helps['close'].Text | Should -Be 'Updates still run on schedule. Back at sign-in.'
        $panel.Fill((New-Status @{ Admin = $true; SignIn = $false; ScheduleOn = $false; NextRun = $null }))
        foreach ($t in @($panel.Helps.Values | ForEach-Object Text) + $panel.StartNote.Text) { $t | Should -Not -BeLike '*permission*' }
        $panel.Helps['close'].Text | Should -Be ''
        $panel.NextRun.Text | Should -Be 'none, scheduled runs are off'
        $panel.Fill((New-Status @{ ScheduleOn = $null; NextRun = $null }))
        $panel.NextRun.Text | Should -Be "not known: Windows didn't say"
        $panel.Fill((New-Status @{ NextRun = $null }))
        $panel.NextRun.Text | Should -Be 'on schedule'
    }
    It 'shows how far a run is, with the button to stop it instead of the ones that start one' {
        $p = New-Object UpdateWindowsApp.RunProgress
        $p.Step = 'winget apps'; $p.Number = 7; $p.Total = 41; $p.StepStarted = Get-Date
        $panel.Fill((New-Status @{ Running = $true; Progress = $p }))
        "$($panel.StartPart.Visibility) $($panel.GoingPart.Visibility)" | Should -Be 'Collapsed Visible'
        $panel.Headline.Text | Should -Be 'A run is going on'
        $panel.Step.Text | Should -Be 'Step 7 of 41, winget apps (just started)'
        "$($panel.Progress.Value) $($panel.Progress.Maximum)" | Should -Be '7 41'
        $panel.Buttons['stop'].IsEnabled | Should -BeTrue
        $panel.Fill((New-Status @{ Running = $true; Stopping = $true }))
        $panel.Buttons['stop'].IsEnabled | Should -BeFalse
        $panel.Buttons['stop'].Content | Should -Be 'Stopping the run...'
        "$($panel.Progress.Visibility) $($panel.Step.Text)" | Should -Be 'Hidden It is getting ready.'
    }
    It 'says there are no runs yet, and turns off what has nothing to open' {
        $none = [NullString]::Value
        $panel.Fill((New-Status @{ Health = $null; Report = $none; HistoryPage = $none; LastRun = $none; LastResult = 'no runs yet' }))
        $panel.Headline.Text | Should -Be 'No runs yet'
        "$($panel.LastRun.Text), $($panel.Health.Text)" | Should -Be 'none yet, known after the first full run'
        foreach ($k in 'report', 'history') { $panel.Buttons[$k].IsEnabled | Should -BeFalse; $panel.Helps[$k].Text | Should -BeLike '*yet: a run writes*' }
        $panel.Buttons['update'].IsEnabled | Should -BeTrue
        $panel.Fill((New-Status))
        $panel.Buttons['report'].IsEnabled | Should -BeTrue
    }
    It 'opens and closes the tools itself, and passes on every other button' {
        "$($panel.ToolsPart.Visibility) $($Automation::GetItemStatus($panel.Buttons['tools']))" | Should -Be 'Collapsed Closed'
        Invoke-Click $panel.Buttons['tools']
        "$($panel.ToolsPart.Visibility) $($Automation::GetItemStatus($panel.Buttons['tools']))" | Should -Be 'Visible Open'
        Invoke-Click $panel.Buttons['tools']
        "$($panel.ToolsPart.Visibility)" | Should -Be 'Collapsed'
        $others = @($panel.Buttons.Keys | Where-Object { $_ -ne 'tools' })
        foreach ($k in $others) { Invoke-Click $panel.Buttons[$k] }
        $pressed -join ' ' | Should -Be ($others -join ' ')
    }
    It 'takes Esc and the arrow keys, and leaves the others alone' {
        $panel.Press('Escape') | Should -BeTrue
        $panel.Press('Return') | Should -BeFalse
        $panel.Press('Tab') | Should -BeFalse
    }
    It 'follows the theme' {
        $panel.Window.Tag = $true
        $panel.Refresh()
        "$($panel.Root.Background.Color)" | Should -Be "#FF$((Get-TestColor 'Card' -Dark).Substring(1))"
        $panel.IsOpen | Should -BeFalse
    }
}

Describe 'Where the panel of the C# icon goes' {
    BeforeAll { function New-Rect($X, $Y, $W, $H) { New-Object Drawing.Rectangle $X, $Y, $W, $H } }
    It 'is by the clock with the taskbar at the <Edge>' -ForEach @(
        @{ Edge = 'bottom'; Area = @(0, 0, 1920, 1032); Bar = @(0, 1032, 1920, 48); At = '1548 420 360 600' }
        @{ Edge = 'top'; Area = @(0, 48, 1920, 1032); Bar = @(0, 0, 1920, 48); At = '1548 60 360 600' }
        @{ Edge = 'left'; Area = @(62, 0, 1858, 1080); Bar = @(0, 0, 62, 1080); At = '74 468 360 600' }
        @{ Edge = 'right'; Area = @(0, 0, 1858, 1080); Bar = @(1858, 0, 62, 1080); At = '1486 468 360 600' }
        @{ Edge = 'bottom, hidden automatically'; Area = @(0, 0, 1920, 1080); Bar = @(0, 1032, 1920, 48); At = '1548 420 360 600' }
        @{ Edge = 'bottom of another screen'; Area = @(0, 0, 1920, 1032); Bar = @(-2560, 1392, 2560, 48); At = '1548 420 360 600' }
        @{ Edge = 'bottom, at 150%'; Area = @(0, 0, 1920, 1008); Bar = @(0, 1008, 1920, 72); Height = 884; Scale = 1.5; At = '1362 18 540 972' }
        @{ Edge = 'bottom, on a screen left of the main one'; Bounds = @(-1920, 0, 1920, 1080); Area = @(-1920, 0, 1920, 1032); At = '-372 420 360 600' }
    ) {
        if (-not $Bounds) { $Bounds = 0, 0, 1920, 1080 }
        if (-not $Height) { $Height = 600; $Scale = 1 }
        $taskbar = if ($Bar) { New-Rect @Bar }
        $p = [UpdateWindowsApp.Panel]::PlaceOn((New-Rect @Bounds), (New-Rect @Area), $taskbar, 360, $Height, $Scale)
        "$($p.X) $($p.Y) $($p.Width) $($p.Height)" | Should -Be $At
    }
}

Describe 'Question of the C# icon' {
    BeforeEach { $said = @{ Yes = $false } }
    AfterEach { $w.Close() }

    It 'has its first paragraph as heading, and No as the safe answer' {
        $w = [UpdateWindowsApp.Question]::Make("Stop the run?`n`nThe rest is not run.`n`nRun it again later.", 'Stop the run', $false, [Action]{ $said.Yes = $true })
        $texts = @(Get-TestTexts $w.Content)
        $texts | Should -Contain 'Stop the run?'
        $texts | Should -Contain "The rest is not run.`n`nRun it again later."
        $yes, $no = $w.Content.Children[1].Child.Children
        "$($yes.Content) $($yes.IsDefault) $($yes.IsCancel)" | Should -Be 'Stop the run False False'
        "$($no.Content) $($no.IsDefault) $($no.IsCancel)" | Should -Be 'No True True'
        [Windows.Input.FocusManager]::GetFocusedElement($w) | Should -Be $no
        $Automation::GetHelpText($no) | Should -BeLike 'Stop the run?*later.'
        $w.Topmost | Should -BeTrue
        Invoke-Click $no
        $said.Yes | Should -BeFalse
    }
    It 'hears yes, and has no heading for one line' {
        $w = [UpdateWindowsApp.Question]::Make('Really?', 'Yes', $true, [Action]{ $said.Yes = $true })
        @(Get-TestTexts $w.Content | Where-Object { $_ -eq 'Really?' }).Count | Should -Be 1
        Invoke-Click $w.Content.Children[1].Child.Children[0]
        $said.Yes | Should -BeTrue
    }
}

Describe 'Theme of the C# parts' {
    It 'has every colour of lib\Colors.csv, <Theme>' -ForEach @(@{ Theme = 'light'; Dark = $false }, @{ Theme = 'dark'; Dark = $true }) {
        $set = [UpdateWindowsApp.Theme]::Colors($Dark, $false)
        $rows = @(Import-Csv (Join-Path $RepoRoot 'lib\Colors.csv'))
        $set.Count | Should -Be $rows.Count
        foreach ($r in $rows) { "$($set[$r.Name].Color)" | Should -Be "#FF$((Get-TestColor $r.Name -Dark:$Dark).Substring(1))"; $set[$r.Name].IsFrozen | Should -BeTrue }
    }
    It 'has Windows'' own colours with high contrast' {
        $set = [UpdateWindowsApp.Theme]::Colors($false, $true)
        foreach ($r in Import-Csv (Join-Path $RepoRoot 'lib\Colors.csv')) { $name = "$($r.Contrast)Color"; $set[$r.Name].Color | Should -Be ([Windows.SystemColors]::$name) -Because $r.Name }
    }
    It 'shows with high contrast how far something is, and a button that is off' {
        $set = [UpdateWindowsApp.Theme]::Colors($false, $true)
        $set['Track'].Color | Should -Not -Be $set['Window'].Color
        $set['OnTrack'].Color | Should -Not -Be $set['Track'].Color
    }
}
