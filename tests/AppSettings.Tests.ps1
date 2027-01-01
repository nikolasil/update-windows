# The settings page of "Update Windows.exe" (launcher\SettingsPage.cs, SettingsEditors.cs), with the functions of
# lib\WindowData.ps1 that read, check and save for it. Off the screen; a schedule is never really changed.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $Ui = [UpdateWindowsApp.Ui]; $Engine = [UpdateWindowsApp.Engine]; $Message = [UpdateWindowsApp.Message]; $Automation = [Windows.Automation.AutomationProperties]
    $Ui::OffScreen = $true
    [UpdateWindowsApp.HostWindow]::Quick = $true
    $main = Join-Path $RepoRoot 'settings.psd1'
    $base = Read-Settings $main $null
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Wait-Idle }
    function Wait-Idle { [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    function Send-Key($Window, [string]$Key, $Control = $Window) {
        foreach ($on in 'PreviewKeyDown', 'KeyDown') {
            $e = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), ([Windows.PresentationSource]::FromVisual($Window)), 0, ([Windows.Input.Key]$Key)
            $e.RoutedEvent = [Windows.Input.Keyboard]::"${on}Event"
            $Control.RaiseEvent($e)
            if ($e.Handled) { break }
        }
        Wait-Idle
    }

    # Every test has a folder of its own as the program's. The functions of lib\ run right here instead of in the program's
    # PowerShell, but those that change something outside, or take long, only note it.
    function New-Folder {
        $script:folder = Join-Path $TestTemp "settings-$(Get-Random)"
        [void](New-Item -ItemType Directory -Force $folder)
        Copy-Item $main $folder
        [UpdateWindowsApp.App]::Use($folder, (Join-Path $folder 'update-logs'))
        $script:local = Join-Path $folder 'settings.local.psd1'
        $script:stepsRead = 0; $script:scheduled = @(); $script:taskOn = $false; $script:updated = 0
        $script:asked = New-Object Collections.ArrayList; $script:reply = 'Cancel'
    }
    $Message::Answer = { [void]$script:asked.Add($args[0]); $script:reply }
    $Engine::Fake = {
        param($What, $Given)
        $with = @{}
        if ($What -notlike '* *') { for ($i = 0; $i + 1 -lt $Given.Count; $i += 2) { $with[$Given[$i]] = $Given[$i + 1] } }
        switch -Wildcard ($What) {
            'Get-StepNames' { $script:stepsRead++; return 'winget apps', 'Docker cleanup', 'Disk cleanup' }
            'Update-ScheduleFromSettings' { if ($script:taskFails) { throw $script:taskFails }; $script:scheduled += (Read-Settings $main $local).ScheduleTime; return }
            'Get-ScheduledTask *' { if ($script:taskOn) { return 'the task' }; return }
            'Update-RunSettings' { $script:updated++; return }
            'Get-CleanupSizes' { if ($script:sizesFail) { throw 'no access' }; return [pscustomobject]@{ Name = 'Temp'; Bytes = 3GB; Freeable = 2GB } }
            '* *' { throw "not known here: $What" }
            default { & $What @with }
        }
    }
    # Opens the page: in a window of its own, or -InMain in one with a main window's place for pages.
    function Open-Settings([switch]$InMain, [switch]$All) {
        $script:p = New-Object UpdateWindowsApp.SettingsPage
        if ($InMain) {
            $script:w = New-Object UpdateWindowsApp.HostWindow 'Main', $false, 1116, 720
            $w.Window.Content = $Ui::Load('<Grid><Button x:Name="First" Content="Home"/><Grid x:Name="Area"/></Grid>')
            $w.Pages = New-Object UpdateWindowsApp.PageStack $w, $w.Window.Content.FindName('Area')
            [void]$w.Open($null)
            [void]$w.Show($p)
        } else {
            $script:w = New-Object UpdateWindowsApp.PageWindow $p, $false
            [void]$w.Open($null)
        }
        while (-not $p.Current) { Wait-Idle }
        if ($All) { [void](Wait-App $p.Made) }
    }
    function Close-Settings {
        $was = $script:reply; $script:reply = 'No'
        $w.Window.Close()
        [void](Wait-App $w.TryClose())
        $script:reply = $was
        $log = Join-Path $folder 'update-logs\window-errors.log'
        if (Test-Path $log) { [IO.File]::ReadAllText($log) | Should -BeNullOrEmpty }
    }
    function Get-Editor([string]$Name) { $p.Editors[$Name] }
    # As if it was typed or ticked, on a card that's there (the page notices it by itself), or not made yet.
    function Get-Card([string]$Name) { $p.ShowSection(($p.Sections | Where-Object Name -eq $p.Editors[$Name].Section)); Wait-Idle; $p.Editors[$Name] }
    function Set-Setting([string]$Name, $Value) { (Get-Card $Name).Set($Value); Wait-Idle }
    function Get-SectionOf([string]$Name) { $p.Sections | Where-Object Name -eq $Name }
    function Save-Page { Invoke-Click $p.SaveButton; Wait-Idle }
    # What the values on the page differ in from others.
    function Get-Differences($From, $Values) {
        @(foreach ($n in $From.Keys) {
            if ($Values) { $v = $Values[$n] } else { $v = $p.Editors[$n].Get() }   # (an if as a value would take a list apart)
            if ((ConvertTo-SettingText $v) -cne (ConvertTo-SettingText $From[$n])) { $n }
        })
    }
    function Get-Problems {
        $values = [ordered]@{}
        foreach ($e in $p.Editors.Values) { $values[$e.Name] = $e.Get() }
        Get-SettingsPageProblems $values
    }
    function Save-Test([hashtable]$Changes) {
        $values = Read-Settings $main $null
        foreach ($k in $Changes.Keys) { $values[$k] = $Changes[$k] }
        [void](Save-LocalSettings $local $values $base)
    }
    function Get-Saved([string]$Name) { (Read-Settings $main $local)[$Name] }
}
AfterAll { $Engine::Fake = $null; $Message::Answer = $null; $Ui::OffScreen = $false; [UpdateWindowsApp.HostWindow]::Quick = $false; Remove-TestFolder }

Describe 'The settings page' {
    BeforeEach { New-Folder }
    AfterEach { Close-Settings }

    It 'has a control for every setting, on one page per section, and first makes those of the first one' {
        Open-Settings
        $p.Editors.Count | Should -Be (Get-DefaultSettings).Count
        $p.Sections.Count | Should -Be 9
        (Get-Editor 'ScheduleDays').Control | Should -Not -BeNullOrEmpty
        [void](Wait-App $p.Made)
        @($p.Editors.Values | Where-Object { -not $_.Control }) | Should -BeNullOrEmpty
        $p.Cleanup | Should -BeNullOrEmpty   # that card starts measuring: only when it's shown
        $script:stepsRead | Should -Be 1
    }
    It 'gives the values back unchanged, with their types' {
        Open-Settings
        foreach ($round in 1, 2) {
            (Get-Problems).Count | Should -Be 0
            Get-Differences $base | Should -BeNullOrEmpty
            foreach ($k in $base.Keys) {
                $v = $p.Editors[$k].Get()
                if ($base[$k] -is [array]) { , $v | Should -BeOfType [array] } else { $v | Should -BeOfType $base[$k].GetType() }
            }
            $p.UnsavedCount | Should -Be 0
            "$($p.SaveBar.Visibility)" | Should -Be 'Collapsed'
            [void](Wait-App $p.Made)   # and again with all the cards
        }
    }
    It 'reads back what is typed or ticked, and notices it by itself' {
        Open-Settings -All
        foreach ($b in (Get-Card 'ScheduleDays').Control.Children) { $b.IsChecked = $true }
        (Get-Editor 'ScheduleTime').Control.Text = '4:30'
        (Get-Card 'RestartWhenNeeded').Control.SelectedItem = 'Restart by itself'
        (Get-Card 'MinFreeSpaceGB').Control.Text = ' 25 '
        (Get-Card 'WingetExclude').Control.Text = "Foo.Bar`r`n`r`n  Baz.Qux  "
        (Get-Card 'WindowsUpdateSkipKBs').Control.Text = 'KB5034441'
        $e = Get-Card 'StepTimeouts'
        1..3 | ForEach-Object { Invoke-Click $e.Add }
        $rows = @($e.Control.Children | ForEach-Object Tag)
        $rows[0].Step.SelectedItem = 'winget apps'; $rows[0].Minutes.Text = '90'
        $rows[1].Step.SelectedItem = 'Docker cleanup'; $rows[1].Minutes.Text = ' 5 '
        (Get-Problems).Count | Should -Be 0
        (Get-Editor 'ScheduleDays').Get() | Should -HaveCount 7
        (Get-Editor 'ScheduleTime').Get() | Should -Be '04:30'
        (Get-Editor 'RestartWhenNeeded').Get() | Should -Be 'auto'
        (Get-Editor 'MinFreeSpaceGB').Get() | Should -Be 25
        (Get-Editor 'MinFreeSpaceGB').Get() | Should -BeOfType [int]
        (Get-Editor 'WingetExclude').Get() | Should -Be @('Foo.Bar', 'Baz.Qux')
        $v = (Get-Editor 'StepTimeouts').Get()
        $v.Count | Should -Be 2
        $v['winget apps'] | Should -Be 90
        $v['Docker cleanup'] | Should -Be 5
        Wait-Idle
        $p.UnsavedCount | Should -Be 7
        $p.Unsaved.Text | Should -Be '7 unsaved changes'
        "$($p.SaveBar.Visibility)" | Should -Be 'Visible'
        (Get-SectionOf 'Schedule').Count.Text | Should -Be '2 changed'
    }
    It 'reports values that do not fit, and goes to the first' {
        Open-Settings -All
        Set-Setting 'StepTimeouts' @{ 'winget apps' = 'soon' }
        (Get-Card 'PushNotifyUrl').Control.Text = 'ntfy.sh/topic'
        Set-Setting 'ScheduleDays' @()
        (Get-Editor 'ScheduleTime').Control.Text = '25:00'
        (Get-Card 'TempFileAgeDays').Control.Text = 'x'
        @((Get-Problems).Keys) | Sort-Object | Should -Be @('PushNotifyUrl', 'ScheduleDays', 'ScheduleTime', 'StepTimeouts', 'TempFileAgeDays')
        $row = (Get-Editor 'StepTimeouts').Control.Children[0].Tag
        $row.Step.SelectedItem = $null; $row.Minutes.Text = '5'
        (Get-Problems).StepTimeouts | Should -Be 'has minutes without a step'
        Save-Page
        $asked[-1] | Should -BeLike "Please fix these first:*- Days: *- Time: must be a time like '03:00'*"
        $p.Current.Name | Should -Be 'Schedule'
        Test-Path $local | Should -BeFalse
    }
    It 'refuses a line that would leave nothing out' {
        Open-Settings -All
        Set-Setting 'WindowsUpdateSkipKBs' @('KB5034441', 'the bad one')
        (Get-Card 'WingetExclude').Control.Text = 'Mozilla.Firefox, Git.Git'
        @((Get-Problems).Keys) | Should -Be @('WindowsUpdateSkipKBs')
        (Get-Editor 'WingetExclude').Get() | Should -Be @('Mozilla.Firefox', 'Git.Git')
        (Get-Editor 'WingetExclude').Control.Text = 'Mozilla Firefox'
        (Get-Problems)['WingetExclude'] | Should -BeLike "needs the app's ID*"
    }
    It 'offers the steps to tick for DisabledSteps, keeping names that are not a whole step name' {
        Open-Settings -All
        $e = Get-Card 'DisabledSteps'
        $e.Set(@('Docker', 'Disk cleanup'))
        @($e.Control.Children | ForEach-Object Tag) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup', 'Docker')
        $e.Get() | Should -Be @('Disk cleanup', 'Docker')
        $e.Control.Children[0].IsChecked = $true
        $e.Get() | Should -Be @('winget apps', 'Disk cleanup', 'Docker')
        $e.Set(@())
        $e.Get().Count | Should -Be 0
    }
    It 'offers the steps to pick for StepTimeouts, and shows the saved ones' {
        Open-Settings -All
        $e = Get-Card 'StepTimeouts'
        $e.Set(@{ 'Old step' = 30; 'winget apps' = 90 })
        $e.Control.Children.Count | Should -Be 2
        @($e.Control.Children[1].Tag.Step.Items) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup')
        $e.Control.Children[0].Tag.Step.Items | Should -Contain 'Old step'
        $e.Get()['Old step'] | Should -Be 30
        $e.Get()['winget apps'] | Should -Be 90
        Invoke-Click $e.Control.Children[0].Tag.Remove
        @($e.Get().Keys) | Should -Be @('winget apps')
        $p.UnsavedCount | Should -Be 1
    }
    It 'shows the steps switched off and the limits of a file also before the steps'' names are known' {
        Save-Test @{ DisabledSteps = [string[]]@('Docker', 'Disk cleanup'); StepTimeouts = @{ 'winget apps' = 7; 'Old step' = 30 } }
        Open-Settings
        (Get-Editor 'DisabledSteps').Get() | Should -Be @('Docker', 'Disk cleanup')
        [void](Wait-App $p.Made)
        $p.UnsavedCount | Should -Be 0
        (Get-Editor 'DisabledSteps').Get() | Should -Be @('Disk cleanup', 'Docker')
        $rows = @((Get-Card 'StepTimeouts').Control.Children | ForEach-Object Tag)
        @($rows[1].Step.SelectedItem, $rows[1].Minutes.Text) | Should -Be @('winget apps', '7')
        @($rows[1].Step.Items) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup')
    }
    It 'switches quiet hours off and on, keeping the times' {
        Open-Settings -All
        Set-Setting 'QuietHours' '23:15-6:45'
        $e = Get-Editor 'QuietHours'
        $e.Get() | Should -Be '23:15-6:45'
        $e.Switch.IsChecked = $false
        $e.Get() | Should -Be ''
        $e.Switch.IsChecked = $true
        $e.Get() | Should -Be '23:15-6:45'
        $e.Until.Text = ''
        (Get-Problems).QuietHours | Should -BeLike 'needs two times*'
    }
    It 'keeps a time typed when the list of times is closed without picking one' {
        Open-Settings
        $t = New-Object UpdateWindowsApp.TimeBox 'Time'
        # (The list doesn't really open without a window, so closing it is told here.)
        $t.Box.Text = '03:00'
        Invoke-Click $t.Open; $t.List.SelectedItem = '05:00'; $t.Pick()
        $t.Box.Text | Should -Be '05:00'
        $t.Box.Text = '03:17'
        Invoke-Click $t.Open; $t.Pick()
        $t.Box.Text | Should -Be '03:17'
        Invoke-Click $t.Open; $t.List.SelectedItem = '05:00'; $t.Pick()
        $t.Box.Text | Should -Be '05:00'
        @($t.List.Items).Count | Should -Be 48
    }
    It 'goes half an hour up and down in a time with the arrow keys, also past midnight' {
        Open-Settings
        $box = (Get-Editor 'ScheduleTime').Control
        $box.Text = '23:45'
        Send-Key $w.Window 'Up' $box; $box.Text | Should -Be '00:15'
        Send-Key $w.Window 'Down' $box; $box.Text | Should -Be '23:45'
        $box.Text = 'late'
        Send-Key $w.Window 'Down' $box; $box.Text | Should -Be 'late'
    }
    It 'has a link back to the default only on settings that differ from it' {
        Open-Settings
        $e = Get-Editor 'WaitWhileInUseMinutes'
        "$($e.Reset.Visibility)" | Should -Be 'Collapsed'
        $e.Control.Text = '90'
        "$($e.Reset.Visibility)" | Should -Be 'Visible'
        $e.Reset.Content | Should -Be 'Reset to 120'
        $e.Card.Root.ToolTip | Should -Be 'WaitWhileInUseMinutes in settings.psd1'
        Invoke-Click $e.Reset
        $e.Control.Text | Should -Be '120'
        "$($e.Reset.Visibility)" | Should -Be 'Collapsed'
        $p.UnsavedCount | Should -Be 0
    }
    It '"Restore all defaults" puts every setting back to settings.psd1, on the page only' {
        Open-Settings -All
        Set-Setting 'MinFreeSpaceGB' 99
        Set-Setting 'DisabledSteps' @('winget apps')
        Invoke-Click $p.DefaultsButton
        Get-Differences $base | Should -BeNullOrEmpty
        $p.Note.Text | Should -Be "Defaults set: the same as what's saved."
        $p.SaveButton.IsEnabled | Should -BeFalse
        Test-Path $local | Should -BeFalse
        $Automation::GetName($p.DefaultsButton) | Should -Be 'Restore all defaults'
    }
    It 'says a default in words, not the way the file writes it' {
        Open-Settings
        foreach ($c in @(@('ScheduleDays', 'Sunday'), @('ScheduleWakePC', 'On'), @('RestartWhenNeeded', 'Just say so'), @('WingetExclude', 'none'), @('StepTimeouts', 'none'), @('UnusedAppDays', '90'))) { (Get-Editor $c[0]).BaseWords | Should -Be $c[1] }
        (Get-Editor 'ScheduleDays').Reset.ToolTip | Should -Be 'Back to the default: Sunday'
    }
    It 'says what the cleanup would free: <Case>' -ForEach @(
        @{ Case = 'as administrator'; Admin = $true; Says = 'Frees about *' }
        @{ Case = 'without, when some folders are closed'; Admin = $false; Says = 'Frees at least *' }
        @{ Case = 'nothing, when it cannot be measured'; Admin = $true; Fails = $true; Says = '' }
    ) {
        $was = [UpdateWindowsApp.App]::Admin; $script:sizesFail = $Fails
        try {
            [UpdateWindowsApp.App]::Admin = New-TestAnswer $Admin
            Open-Settings
            $p.ShowSection((Get-SectionOf 'Cleanup')); Wait-Idle
            $p.Cleanup.Fact.Text | Should -BeLike $Says
            if ($Fails) { $p.CleanupTotal.Text | Should -Be ''; Remove-Item (Join-Path $folder 'update-logs\window-errors.log') }
        } finally { [UpdateWindowsApp.App]::Admin = $was; $script:sizesFail = $false }
    }
    It 'has "Clean up now" at the end of the Cleanup section: measures, asks, and starts that step' {
        Open-Settings
        $script:started = $null
        $was = [UpdateWindowsApp.App]::Start; $admin = [UpdateWindowsApp.App]::Admin
        [UpdateWindowsApp.App]::Start = [Action[string[]]]{ param($Options) $script:started = $Options -join ' ' }
        [UpdateWindowsApp.App]::Admin = New-TestAnswer $false
        try {
            $p.ShowSection((Get-SectionOf 'Cleanup')); Wait-Idle
            $p.Cleanup.Button.Content | Should -Be 'Clean up now...'
            (Get-SectionOf 'Cleanup').Panel.Children[-1].IsAncestorOf($p.Cleanup.Button) | Should -BeTrue
            $p.Cleanup.Fact.Text | Should -Be "Frees at least $(Format-Size 2GB)"
            $p.CleanupTotal.Text | Should -BeLike '*the cleanup would free about*'
            (Get-Editor 'TempFileAgeDays').Control.Text = '9'
            Invoke-Click $p.Cleanup.Button
            $asked[-1] | Should -BeLike 'Save your changes first?*'
            $asked.Count | Should -Be 1
            $script:reply = 'Yes'
            Invoke-Click $p.Cleanup.Button
            $asked[-1] | Should -BeLike 'Clean up now?*older than 9 days*'
            Get-Saved 'TempFileAgeDays' | Should -Be 9
            $script:started | Should -Be '-Window Run -Only "Disk cleanup"'
        } finally { [UpdateWindowsApp.App]::Start = $was }
    }
    It 'treats a value written another way as the same, and a capital in an address as a change' {
        Set-Content -LiteralPath $local -Value "@{ ScheduleTime = '3:00'; ScheduleDays = @('sunday'); PushNotifyUrl = 'https://ntfy.sh/a' }"
        Open-Settings
        $p.UnsavedCount | Should -Be 0
        (Get-Editor 'ScheduleTime').Control.Text | Should -Be '03:00'
        (Get-Card 'PushNotifyUrl').Control.Text = 'https://ntfy.sh/A'
        $p.UnsavedCount | Should -Be 1
    }
    It 'shows only the settings that match, from every section, and says how many in each' {
        Open-Settings
        function Get-Hits { @($p.Editors.Values | Where-Object { "$($_.Slot.Visibility)" -eq 'Visible' -and "$($_.Slot.Parent.Visibility)" -eq 'Visible' } | ForEach-Object Name) }
        $p.Search.Text = 'battery'; Wait-Idle
        $shown = Get-Hits
        $shown | Should -Contain 'LightRunOnBattery'
        $shown | Should -Contain 'MinBatteryPercent'
        $shown | Should -Not -Contain 'ScheduleWakePC'
        $p.Found.Text | Should -Be "$($shown.Count) found"
        ($p.Sections | ForEach-Object { [int]($_.Count.Text -replace '\D') } | Measure-Object -Sum).Sum | Should -Be $shown.Count
        (Get-Editor 'LightRunOnBattery').Control | Should -Not -BeNullOrEmpty
        $p.UnsavedCount | Should -Be 0
        $p.Search.Text = 'no such words here xyz'
        Get-Hits | Should -BeNullOrEmpty
        $p.Found.Text | Should -Be 'Nothing found'
        $p.Search.Text = 'MinBatteryPercent'   # its real name finds it too
        Get-Hits | Should -Contain 'MinBatteryPercent'
        # Esc ends the search first.
        Send-Key $w.Window 'Escape' $p.Search
        $p.Search.Text | Should -Be ''
        $p.IsGone | Should -BeFalse
        Get-Hits | Should -Contain 'ScheduleWakePC'
        (Get-SectionOf 'Schedule').Count.Text | Should -Be ''
        "$((Get-SectionOf 'Checks before the run').Panel.Visibility)" | Should -Be 'Collapsed'
        "$($p.Found.Visibility)" | Should -Be 'Collapsed'
    }
    It 'starts with the keyboard at the sections, and in little room makes its list narrower' {
        Open-Settings -All
        [Windows.Input.FocusManager]::GetFocusedElement($w.Window) | Should -Be $p.Sections[0].Nav
        $p.Resized(1100); (Get-Editor 'DisabledSteps').Control.Columns | Should -Be 3
        $p.Resized(790); (Get-Editor 'DisabledSteps').Control.Columns | Should -Be 2
        $p.Root.FindName('ListColumn').Width.Value | Should -Be 168
    }
}

Describe 'Saving on the settings page' {
    BeforeAll {
        # Every setting at another value than its default, as a file could have it.
        $other = @{}
        foreach ($n in $base.Keys) {
            $other[$n] = switch (Get-SettingKind $n) {
                'bool' { -not $base[$n] }
                'int' { $base[$n] + 3 }
                'choice' { @($SettingChoices[$n] | Where-Object { $_ -ne $base[$n] })[0] }
                'days' { , [string[]]@('Tuesday', 'Friday') }
                'time' { '14:25' }
                'list' { , [string[]]@('Docker cleanup', 'my own.thing') }
                'map' { @{ 'winget apps' = 7; 'Old step' = 30 } }
                'text' { if ($n -eq 'QuietHours') { '' } else { 'https://ntfy.sh/Abc' } }
            }
        }
        $other.WindowsUpdateSkipKBs = [string[]]@('KB5034441'); $other.WingetExclude = [string[]]@('Mozilla.Firefox', 'Git.Git')
    }
    BeforeEach { New-Folder }
    AfterEach { Close-Settings }

    It 'keeps every setting as it was, except the one changed (<Name>)' -ForEach @(
        @{ Name = 'ScheduleTime'; Value = '05:30'; All = $false }, @{ Name = 'MinFreeSpaceGB'; Value = 77; All = $true }
    ) {
        Save-Test $other
        $script:taskOn = $true
        Open-Settings -InMain -All:$All
        @($p.Editors.Values | Where-Object { -not $_.Changed }) | Should -BeNullOrEmpty
        Get-Differences $other | Should -BeNullOrEmpty
        $p.UnsavedCount | Should -Be 0
        (Get-Card $Name).Control.Text = "$Value"
        $p.UnsavedCount | Should -Be 1
        Save-Page
        Get-Differences $other (Read-Settings $main $local) | Should -Be @($Name)
        Get-Saved $Name | Should -Be $Value
    }
    It 'keeps what was typed when the rest is made, and imports into cards made and not made' {
        Save-Test $other
        Open-Settings
        (Get-Editor 'ScheduleTime').Control.Text = '06:45'
        $file = Join-Path $folder 'other pc.psd1'
        Set-Content -LiteralPath $file -Value '@{ MinFreeSpaceGB = 44; NoSuchSetting = 1 }'
        [UpdateWindowsApp.SettingsPage]::PickFile = { $file }
        try { Invoke-Click $p.ImportButton } finally { [UpdateWindowsApp.SettingsPage]::PickFile = $null }
        $asked[-1] | Should -BeLike 'Imported, except:*NoSuchSetting*'
        $p.Note.Text | Should -BeLike 'Imported, not saved yet: Save keeps them, Cancel doesn''t.'
        [void](Wait-App $p.Made)
        Get-Differences $base | Should -Be @('MinFreeSpaceGB')
        Get-Saved 'MinFreeSpaceGB' | Should -Be $other.MinFreeSpaceGB
    }
    It 'exports what differs from the defaults, with a word about the address' {
        Save-Test @{ PushNotifyUrl = 'https://ntfy.sh/a'; MinFreeSpaceGB = 44 }
        Open-Settings
        $file = Join-Path $folder 'export.psd1'
        [UpdateWindowsApp.SettingsPage]::PickFile = { $file }
        try { Invoke-Click $p.ExportButton } finally { [UpdateWindowsApp.SettingsPage]::PickFile = $null }
        $asked[-1] | Should -BeLike 'Exported 2 settings that differ from the defaults to:*keep the file private.'
        $r = Import-SettingsFile $file $main
        $r.Problems | Should -BeNullOrEmpty
        $r.Values.MinFreeSpaceGB | Should -Be 44
        (Get-Content $file)[0] | Should -BeLike '# Update Windows settings exported from*'
    }
    It 'stays open and says why when saving on closing fails' {
        Open-Settings
        (Get-Editor 'ScheduleTime').Control.Text = '05:30'
        $script:reply = 'Yes'
        Set-Content $local '@{ }'
        $lock = [IO.File]::Open($local, 'Open', 'Read', 'Read')   # another program has it open
        try { Wait-App $w.TryClose() | Should -BeFalse } finally { $lock.Dispose() }
        $asked[-1] | Should -BeLike "Couldn't save the settings: *"
        $p.UnsavedCount | Should -Be 1
        Remove-Item (Join-Path $folder 'update-logs\window-errors.log')
        Wait-App $w.TryClose() | Should -BeTrue
        Get-Saved 'ScheduleTime' | Should -Be '05:30'
    }
    It 'asks about unsaved changes on closing, and saves values of sections never opened' {
        Save-Test @{ UnusedAppsIgnore = @('7-Zip'); StepTimeouts = @{ 'Old step' = 30 }; DisabledSteps = @('Docker') }
        $script:taskOn = $true
        Open-Settings
        (Get-Editor 'ScheduleTime').Control.Text = 'late'
        Wait-App $w.TryClose() | Should -BeFalse
        $asked[-1] | Should -BeLike 'Save your changes?*1 setting changed*'
        $script:reply = 'Yes'
        Wait-App $w.TryClose() | Should -BeFalse
        $asked[-1] | Should -BeLike "Please fix these first:*- Time: must be a time like '03:00'"
        Get-Saved 'ScheduleTime' | Should -Be '03:00'
        (Get-Editor 'ScheduleTime').Control.Text = '05:30'
        Wait-App $w.TryClose() | Should -BeTrue
        Get-Saved 'ScheduleTime' | Should -Be '05:30'
        Get-Saved 'UnusedAppsIgnore' | Should -Be @('7-Zip')
        (Get-Saved 'StepTimeouts')['Old step'] | Should -Be 30
        Get-Saved 'DisabledSteps' | Should -Be @('Docker')
        @(Get-Content $local | Where-Object { $_ -match ' = ' }).Count | Should -Be 4
        $asked.Count | Should -Be 4
    }
    It 'closes without saving when told so, or with Cancel' {
        Open-Settings
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        Invoke-Click $p.CancelButton
        $p.IsGone | Should -BeTrue
        $asked.Count | Should -Be 0
        Open-Settings
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        $script:reply = 'No'
        Wait-App $w.TryClose() | Should -BeTrue
        Test-Path $local | Should -BeFalse
    }
    It 'keeps what was saved elsewhere while the page was open' {
        Set-Content -LiteralPath $local -Value "@{ KeepPackages = @('one') }"
        Open-Settings -InMain -All
        [void](Add-LocalSettingItems $folder 'KeepPackages' @('two'))
        [void](Add-LocalSettingItems $folder 'UnusedAppsIgnore' @('Game'))
        Set-Setting 'MinFreeSpaceGB' 44
        Set-Setting 'KeepPackages' @('one', 'three')
        $p.UnsavedCount | Should -Be 2
        Save-Page
        Get-Saved 'MinFreeSpaceGB' | Should -Be 44
        Get-Saved 'KeepPackages' | Should -Be @('one', 'three', 'two')
        Get-Saved 'UnusedAppsIgnore' | Should -Be @('Game')
        # The page shows that too.
        (Get-Editor 'KeepPackages').Get() | Should -Be @('one', 'three', 'two')
        (Get-Editor 'UnusedAppsIgnore').Get() | Should -Be @('Game')
        $p.UnsavedCount | Should -Be 0
    }
    It 'stays after saving, says so, and saves again without losing anything' {
        Save-Test @{ UnusedAppsIgnore = @('7-Zip'); StepTimeouts = @{ 'Old step' = 30 }; DisabledSteps = @('Docker'); PushNotifyUrl = 'https://ntfy.sh/Abc'; MinFreeSpaceGB = 33 }
        Open-Settings -InMain
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        $p.Unsaved.Text | Should -Be '1 unsaved change'
        Save-Page
        $p.IsGone | Should -BeFalse
        $p.Unsaved.Text | Should -Be 'Saved'
        "$($p.SaveBar.Visibility) $($p.SaveButton.Visibility) $($p.UndoButton.Visibility)" | Should -Be 'Visible Collapsed Collapsed'
        $script:updated | Should -Be 1   # what the main window works with
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '80'
        "$($p.SaveButton.Visibility) $($p.Unsaved.Text)" | Should -Be 'Visible 1 unsaved change'
        Save-Page
        $p.ShowSection((Get-SectionOf 'What gets updated'))
        "$($p.SaveBar.Visibility)" | Should -Be 'Collapsed'
        Get-Saved 'WaitWhileInUseMinutes' | Should -Be 80
        @(Get-Content $local | Where-Object { $_ -match ' = ' }).Count | Should -Be 6
        $asked | Should -BeNullOrEmpty
    }
    It 'puts everything back with Discard, and stays' {
        Open-Settings -InMain -All
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        Save-Page
        (Get-Card 'MinFreeSpaceGB').Control.Text = '99'
        (Get-Card 'ScheduleTime').Control.Text = 'late'
        $p.UnsavedCount | Should -Be 2
        "$($p.UndoButton.Visibility) $($p.CancelButton.Visibility)" | Should -Be 'Visible Collapsed'
        Invoke-Click $p.UndoButton
        $p.UnsavedCount | Should -Be 0
        "$($p.SaveBar.Visibility)" | Should -Be 'Collapsed'
        (Get-Editor 'ScheduleTime').Control.Text | Should -Be '03:00'
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text | Should -Be '90'
        (Get-Editor 'MinFreeSpaceGB').Get() | Should -Be $base.MinFreeSpaceGB
        $asked | Should -BeNullOrEmpty
    }
    It 'asks once before it goes for another page, and stays when told to' {
        Open-Settings -InMain
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        Wait-App $w.CloseViews() | Should -BeFalse
        $asked.Count | Should -Be 1
        $asked[0] | Should -BeLike 'Save your changes?*'
        $script:reply = 'Yes'
        Wait-App $w.CloseViews() | Should -BeTrue
        $p.IsGone | Should -BeTrue
        Get-Saved 'WaitWhileInUseMinutes' | Should -Be 90
    }
    It 'asks to apply a changed schedule right after saving, also when it is saved on leaving, and once' {
        Open-Settings -InMain
        $script:reply = 'Yes'
        (Get-Editor 'ScheduleTime').Control.Text = '04:00'
        Save-Page
        $asked | Should -Be @('Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)')
        $script:scheduled | Should -Be @('04:00')
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        Save-Page
        $asked.Count | Should -Be 1
        $script:taskOn = $true
        (Get-Editor 'ScheduleTime').Control.Text = '05:00'
        Wait-App $w.CloseViews() | Should -BeTrue
        $asked[-1] | Should -BeLike 'The schedule changed. Apply it now?*'
        $script:scheduled | Should -Be @('04:00', '05:00')
    }
    It 'says so when the schedule could not be changed' {
        Open-Settings -InMain
        $script:reply = 'Yes'; $script:taskFails = 'The operation was canceled by the user'
        try { (Get-Editor 'ScheduleTime').Control.Text = '04:00'; Save-Page } finally { $script:taskFails = $null }
        $asked[-1] | Should -BeLike "Your settings are saved, but the schedule wasn't changed: The operation was canceled by the user*"
        Get-Saved 'ScheduleTime' | Should -Be '04:00'
    }
    It 'by itself, closes after saving and asks about the schedule then' {
        Open-Settings   # (only so that there is one to close afterwards)
        $script:reply = 'Yes'
        $script:alone = [UpdateWindowsApp.SettingsPage]::OpenAlone()
        $window = $Ui::Open[-1]
        $page = $null
        $find = { param($In) foreach ($c in [Windows.LogicalTreeHelper]::GetChildren($In)) { if ($c -is [Windows.FrameworkElement]) { if ($c.Tag -and $c.Tag.Name -eq 'ScheduleTime') { return $c.Tag }; & $find $c } } }
        $end = (Get-Date).AddSeconds(10)
        while (-not $page -and (Get-Date) -lt $end) { Wait-Idle; $page = & $find $window }
        $page.Control.Text = '04:00'
        $save = & { $root = $window.Content.Children[0].Child; $root.FindName('SaveButton') }
        Invoke-Click $save
        [void](Wait-App $alone)
        $script:scheduled | Should -Be @('04:00')
        $script:updated | Should -Be 0
    }
    It 'shows the standard settings when the file cannot be read, says so, and keeps that file when it saves' {
        Set-Content -LiteralPath $local -Value "@{ MinFreeSpaceGB = 33`n  PushNotifyUrl = 'https://x }"
        Open-Settings -InMain -All
        $asked[0] | Should -BeLike "*The standard settings are shown here instead. Save keeps the old file next to the new one, as settings.local.psd1.broken-*"
        Get-Differences $base | Should -BeNullOrEmpty
        (Get-Card 'MinFreeSpaceGB').Control.Text = '44'
        Save-Page
        $kept = @(Get-ChildItem $folder -Filter 'settings.local.psd1.broken-*')
        $kept | Should -HaveCount 1
        Get-Content -LiteralPath $kept[0].FullName -Raw | Should -BeLike '*MinFreeSpaceGB = 33*'
        Get-Saved 'MinFreeSpaceGB' | Should -Be 44
    }
    It 'says which settings of the file were left out' {
        Set-Content -LiteralPath $local -Value '@{ MinFreeSpaceGB = 33; ScheduleTime = ''late'' }'
        Open-Settings -All
        $asked[0] | Should -BeLike 'Some settings were left out.*ScheduleTime*What is used instead is shown here. Save takes the ones left out of the file.'
        (Get-Editor 'MinFreeSpaceGB').Get() | Should -Be 33
    }
    It 'says so when it cannot save, and keeps the changes on the page' {
        Open-Settings -InMain
        (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
        $file = [IO.File]::Open($local, 'Create', 'ReadWrite', 'None')   # as another program would have it
        try { Save-Page } finally { $file.Dispose() }
        $asked[-1] | Should -BeLike "Couldn't save the settings: *"
        $p.UnsavedCount | Should -Be 1
        $p.Unsaved.Text | Should -Be '1 unsaved change'
        $p.WasSaved | Should -BeFalse
    }
}

Describe 'The schedule from the settings page' {
    It 'registers the task as administrator, and else asks Windows for that' {
        New-Folder
        Save-Test @{ ScheduleTime = '04:00' }
        Mock Register-UpdateTask { }
        Mock Restart-Elevated { }
        Mock Test-IsAdmin { $true }
        Update-ScheduleFromSettings $folder
        Should -Invoke Register-UpdateTask -Times 1 -Exactly -ParameterFilter { $Settings.ScheduleTime -eq '04:00' }
        Mock Test-IsAdmin { $false }
        Update-ScheduleFromSettings $folder
        Should -Invoke Restart-Elevated -Times 1 -Exactly -ParameterFilter { $Options.Schedule -and $Options.Windowed -and $ScriptPath -eq (Join-Path $folder 'update.ps1') }
    }
}

Describe 'The settings page with the program''s own PowerShell' {
    It 'reads, checks and saves through it' {
        New-Folder
        Copy-Item (Join-Path $RepoRoot 'lib'), (Join-Path $RepoRoot 'steps'), (Join-Path $RepoRoot 'VERSION') $folder -Recurse
        Set-Content -LiteralPath $local -Value "@{ KeepPackages = @('one'); StepTimeouts = @{ 'winget apps' = 7 }; DisabledSteps = @('WSL') }"
        $fake = $Engine::Fake; $Engine::Fake = $null
        try {
            Open-Settings -InMain -All
            (Get-Editor 'DisabledSteps').Control.Children.Count | Should -BeGreaterThan 30
            (Get-Editor 'WaitWhileInUseMinutes').Control.Text = 'x'
            Invoke-Click $p.SaveButton
            $end = (Get-Date).AddSeconds(10)
            while (-not $asked.Count -and (Get-Date) -lt $end) { Wait-Idle }
            $asked[-1] | Should -BeLike 'Please fix these first:*'
            (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '90'
            Invoke-Click $p.SaveButton
            $end = (Get-Date).AddSeconds(10)
            while ($p.Unsaved.Text -ne 'Saved' -and (Get-Date) -lt $end) { Wait-Idle }
            Get-Saved 'WaitWhileInUseMinutes' | Should -Be 90
            Get-Saved 'KeepPackages' | Should -Be @('one')
            (Get-Saved 'StepTimeouts')['winget apps'] | Should -Be 7
            Get-Saved 'DisabledSteps' | Should -Be @('WSL')
            # A save that fails there says so, and what was changed stays, marked as not saved.
            $asked.Clear()
            (Get-Editor 'WaitWhileInUseMinutes').Control.Text = '80'
            $file = [IO.File]::Open($local, 'Open', 'ReadWrite', 'None')
            try {
                Invoke-Click $p.SaveButton
                $end = (Get-Date).AddSeconds(10)
                while (-not $asked.Count -and (Get-Date) -lt $end) { Wait-Idle }
            } finally { $file.Dispose() }
            $asked[-1] | Should -BeLike "Couldn't save the settings: *"
            "$($p.UnsavedCount) $($p.Unsaved.Text) $($p.SaveButton.IsEnabled)" | Should -Be '1 1 unsaved change True'
            (Get-Editor 'WaitWhileInUseMinutes').Control.Text | Should -Be '80'
            Get-Saved 'WaitWhileInUseMinutes' | Should -Be 90
            Close-Settings
        } finally { $Engine::Fake = $fake }
    }
}
