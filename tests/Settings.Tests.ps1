# Settings checks (lib\Settings.ps1), the settings window (lib\SettingsWindow.ps1, built but not
# shown) and the menu (lib\Menu.ps1).

# Mock bodies run in other scopes, so the answers they hand out are global (and removed afterwards).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'Checking setting values' {
    It 'accepts every default' {
        $d = Get-DefaultSettings
        @($d.Keys | Where-Object { Test-SettingValue $_ $d[$_] }) | Should -BeNullOrEmpty
    }
    It 'accepts everything in settings.psd1' {
        $s = Import-PowerShellDataFile (Join-Path $RepoRoot 'settings.psd1')
        @($s.Keys | Where-Object { Test-SettingValue $_ $s[$_] }) | Should -BeNullOrEmpty
    }
    It 'rejects <Name> = <Show>' -ForEach @(
        @{ Name = 'MinFreeSpaceGB';    Value = 'ten';                Show = "'ten'";      Why = '*whole number*' }
        @{ Name = 'MinFreeSpaceGB';    Value = -1;                   Show = '-1';         Why = '*0 or more*' }
        @{ Name = 'StepTimeoutMinutes'; Value = 0;                   Show = '0';          Why = '*1 or more*' }
        @{ Name = 'MinBatteryPercent'; Value = 150;                  Show = '150';        Why = '*0 to 100*' }
        @{ Name = 'Notifications';     Value = 'yes';                Show = "'yes'";      Why = '*$true or $false*' }
        @{ Name = 'RestartWhenNeeded'; Value = 'sometimes';          Show = "'sometimes'"; Why = "*'never', 'ask', 'auto'*" }
        @{ Name = 'ScheduleDays';      Value = @('Sunday', 'Funday'); Show = 'Funday';    Why = '*Funday*' }
        @{ Name = 'ScheduleDays';      Value = @();                  Show = '@()';        Why = '*at least one day*' }
        @{ Name = 'ScheduleTime';      Value = '25:00';              Show = "'25:00'";    Why = "*like '03:00'*" }
        @{ Name = 'StepTimeouts';      Value = @{ 'winget apps' = 0 }; Show = '0 minutes'; Why = "*'winget apps'*" }
        @{ Name = 'PushNotifyUrl';     Value = 'ntfy.sh/x';          Show = "'ntfy.sh/x'"; Why = '*https://*' }
        @{ Name = 'WingetExclude';     Value = @(1, 2);              Show = '@(1, 2)';    Why = '*list of names*' }
    ) {
        Test-SettingValue $Name $Value | Should -BeLike $Why
    }
    It 'accepts a single word for a list, and lowercase choices' {
        Test-SettingValue 'DisabledSteps' 'Docker' | Should -BeNullOrEmpty
        Test-SettingValue 'ScheduleTime' '3:30' | Should -BeNullOrEmpty
    }
}

Describe 'Reading settings files' {
    It 'keeps the earlier value for a bad one, suggests the right name for a typo, and lists both' {
        $main = Join-Path $TestTemp 'main.psd1'; $local = Join-Path $TestTemp 'local.psd1'
        Set-Content $main "@{ MinFreeSpaceGB = 20 }"
        Set-Content $local "@{ MinFreeSpaceGB = 'lots'; ScheduelTime = '04:00'; ScheduleTime = '05:00' }"
        $s = Read-Settings $main $local
        $s.MinFreeSpaceGB | Should -Be 20
        $s.ScheduleTime | Should -Be '05:00'
        $SettingProblems | Should -HaveCount 2
        $SettingProblems | Should -Contain "local.psd1: MinFreeSpaceGB must be a whole number - using 20 instead."
        $SettingProblems | Should -Contain "local.psd1: unknown setting 'ScheduelTime' ignored (did you mean ScheduleTime?)."
    }
    It 'reports a file it cannot read' {
        $bad = Join-Path $TestTemp 'bad.psd1'
        Set-Content $bad '@{ MinFreeSpaceGB = '
        [void](Read-Settings $bad $null)
        $SettingProblems | Should -HaveCount 1
        $SettingProblems[0] | Should -BeLike "Couldn't read bad.psd1*"
        # Never what is in it: it ends up in reports and support bundles.
        Set-Content $bad "@{", "  PushNotifyUrl = https://ntfy.sh/my-private-topic", "}"
        [void](Read-Settings $bad $null)
        $SettingProblems | Should -HaveCount 1
        "$SettingProblems" | Should -Not -BeLike '*private-topic*'
    }
    It 'has no problems with the real settings.psd1' {
        [void](Read-Settings (Join-Path $RepoRoot 'settings.psd1') $null)
        $SettingProblems | Should -BeNullOrEmpty
    }
}

Describe 'Close names' {
    It 'finds <Typo> -> <Name>' -ForEach @(
        @{ Typo = 'ScheduelTime'; Name = 'ScheduleTime' }
        @{ Typo = 'minfreespacegb'; Name = 'MinFreeSpaceGB' }
        @{ Typo = 'Notification'; Name = 'Notifications' }
    ) { Get-ClosestSettingName $Typo | Should -Be $Name }
    It 'suggests nothing for an unrelated word' { Get-ClosestSettingName 'Banana' | Should -BeNullOrEmpty }
}

Describe 'Help text from settings.psd1' {
    BeforeAll { $help = Get-SettingsHelp (Join-Path $RepoRoot 'settings.psd1') }
    It 'covers every setting, in the file order' {
        $help.Count | Should -Be (Get-DefaultSettings).Count
        @($help.Keys)[0] | Should -Be 'ScheduleDays'
    }
    It 'knows each setting''s section and comment' {
        $help['MinFreeSpaceGB'].Section | Should -Be 'Checks before the run'
        $help['MinFreeSpaceGB'].Help | Should -Be 'The run is cancelled if C: has less free space than this, in GB. 0 = never.'
        $help['ScheduleDays'].Section | Should -Be 'Schedule'
    }
    It 'keeps indented example lines on lines of their own' {
        $help['PushNotifyUrl'].Help | Should -BeLike "*:`nntfy *"
    }
}

Describe 'Exporting and importing settings' {
    It 'exports the settings that differ from the defaults, and imports them back' {
        $main = Join-Path $RepoRoot 'settings.psd1'
        $base = Read-Settings $main $null
        $values = [ordered]@{}; foreach ($k in $base.Keys) { $values[$k] = $base[$k] }
        $values.UnusedAppDays = 30
        $values.SelfUpdate = 'tell'
        $file = Join-Path $TestTemp 'exported.psd1'
        $names = @(Save-LocalSettings $file $values $base @('# exported'))
        $names | Sort-Object | Should -Be @('SelfUpdate', 'UnusedAppDays')
        (Get-Content $file)[0] | Should -Be '# exported'
        $r = Import-SettingsFile $file $main
        $r.Values.UnusedAppDays | Should -Be 30
        $r.Values.SelfUpdate | Should -Be 'tell'
        $r.Problems | Should -BeNullOrEmpty
        Set-Content $file "@{ UnusedAppDays = 30; NoSuchSetting = 1 }"
        $r = Import-SettingsFile $file $main
        $r.Values.UnusedAppDays | Should -Be 30
        $r.Problems | Should -HaveCount 1
    }
    It 'has Import and Export buttons in the settings window' {
        $main = Join-Path $RepoRoot 'settings.psd1'
        $s = Read-Settings $main $null
        $ui = New-SettingsForm (Get-SettingsHelp $main) $s $s
        [Windows.Automation.AutomationProperties]::GetName($ui.ImportButton) | Should -Be 'Import...'
        [Windows.Automation.AutomationProperties]::GetName($ui.ExportButton) | Should -Be 'Export...'
        $ui.Window.Close()
    }
}

Describe 'Saving settings.local.psd1' {
    It 'writes only what differs from settings.psd1, in a form Read-Settings reads back' {
        $base = Get-DefaultSettings
        $values = Get-DefaultSettings
        $values.ScheduleDays = @('Monday', 'Friday')
        $values.Notifications = $false
        $values.StepTimeouts = @{ "Bob's step" = 90 }
        $values.PushNotifyUrl = 'https://ntfy.sh/a'
        $path = Join-Path $TestTemp 'saved.psd1'
        $written = Save-LocalSettings $path $values $base
        $written | Sort-Object | Should -Be @('Notifications', 'PushNotifyUrl', 'ScheduleDays', 'StepTimeouts')
        $back = Read-Settings $null $path
        $SettingProblems | Should -BeNullOrEmpty
        $back.ScheduleDays | Should -Be @('Monday', 'Friday')
        $back.Notifications | Should -BeFalse
        $back.StepTimeouts["Bob's step"] | Should -Be 90
        $back.PushNotifyUrl | Should -Be 'https://ntfy.sh/a'
    }
    It 'writes <Show> as <Text>' -ForEach @(
        @{ Show = 'a bool';       Value = $true;              Text = '$true' }
        @{ Show = 'a number';     Value = 10;                 Text = '10' }
        @{ Show = 'text';         Value = "it's";             Text = "'it''s'" }
        @{ Show = 'a list';       Value = @('a', 'b');        Text = "@('a', 'b')" }
        @{ Show = 'an empty list'; Value = @();               Text = '@()' }
        @{ Show = 'a map';        Value = @{ b = 2; a = 1 };  Text = "@{ 'a' = 1; 'b' = 2 }" }
    ) { ConvertTo-SettingText $Value | Should -Be $Text }
}

Describe 'Settings window' {
    BeforeAll {
        $main = Join-Path $RepoRoot 'settings.psd1'
        $base = Read-Settings $main $null
        $stepNames = @('winget apps', 'Docker cleanup', 'Disk cleanup')
        $ui = New-SettingsForm (Get-SettingsHelp $main) $base $base $stepNames
        function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
        function Set-TestSetting([string]$Name, $Value) { Set-SettingEditor $ui.Editors[$Name] $Value; Update-SettingsView $ui }
        # What the window's values differ in from settings.psd1.
        function Get-TestChanges { $r = Get-SettingsFormValues $ui.Editors; @($r.Values.Keys | Where-Object { (ConvertTo-SettingText $r.Values[$_]) -cne (ConvertTo-SettingText $base[$_]) }) }
    }
    AfterAll { $ui.Close = $true; $ui.Window.Close() }

    It 'has a control for every setting, on one page per section' {
        $ui.Editors.Count | Should -Be (Get-DefaultSettings).Count
        $ui.Sections.Count | Should -Be 9
        $ui.SectionList.Children.Count | Should -Be 9
        # Only the first section's cards are made when it opens.
        $ui.Editors.ScheduleDays.Control | Should -Not -BeNullOrEmpty
        $ui.Editors.WingetExclude.Control | Should -BeNullOrEmpty
    }
    It 'gives the values back unchanged, from sections not opened yet too' {
        $r = Get-SettingsFormValues $ui.Editors
        $r.Problems.Count | Should -Be 0
        Get-TestChanges | Should -BeNullOrEmpty
        foreach ($k in $base.Keys) { if ($base[$k] -is [array]) { , $r.Values[$k] | Should -BeOfType [array] } }
        $ui.UnsavedCount | Should -Be 0
        "$($ui.Bar.Visibility)" | Should -Be 'Collapsed'
    }
    It 'shows the current values, and gives them back unchanged, with their types' {
        foreach ($s in $ui.Sections.Keys) { Show-SettingsSection $ui $s }
        @($ui.Editors.Values | Where-Object { -not $_.Control }) | Should -BeNullOrEmpty
        $r = Get-SettingsFormValues $ui.Editors
        $r.Problems.Count | Should -Be 0
        Get-TestChanges | Should -BeNullOrEmpty
        foreach ($k in $base.Keys) {
            if ($base[$k] -is [array]) { , $r.Values[$k] | Should -BeOfType [array] }
            else { $r.Values[$k] | Should -BeOfType $base[$k].GetType() }
        }
        $ui.UnsavedCount | Should -Be 0
    }
    It 'reads back what is typed or ticked' {
        foreach ($b in $ui.Editors.ScheduleDays.Control.Values) { $b.IsChecked = $true }
        $ui.Editors.ScheduleTime.Control.Text = '4:30'
        $ui.Editors.RestartWhenNeeded.Control.SelectedItem = 'Restart by itself'
        $ui.Editors.MinFreeSpaceGB.Control.Text = ' 25 '
        $ui.Editors.WingetExclude.Control.Text = "Foo.Bar`r`n`r`n  Baz.Qux  "
        $ui.Editors.WindowsUpdateSkipKBs.Control.Text = 'KB5034441'
        $e = $ui.Editors.StepTimeouts
        Invoke-Click $e.AddButton; Invoke-Click $e.AddButton; Invoke-Click $e.AddButton
        $rows = @($e.Control.Children | ForEach-Object { $_.Tag })
        $rows[0].Step.SelectedItem = 'winget apps'; $rows[0].Minutes.Text = '90'
        $rows[1].Step.SelectedItem = 'Docker cleanup'; $rows[1].Minutes.Text = ' 5 '
        $r = Get-SettingsFormValues $ui.Editors
        $r.Problems.Count | Should -Be 0
        $v = $r.Values
        $v.ScheduleDays | Should -HaveCount 7
        $v.ScheduleTime | Should -Be '04:30'
        $v.RestartWhenNeeded | Should -Be 'auto'
        $v.MinFreeSpaceGB | Should -Be 25
        $v.MinFreeSpaceGB | Should -BeOfType [int]
        $v.WingetExclude | Should -Be @('Foo.Bar', 'Baz.Qux')
        , $v.WindowsUpdateSkipKBs | Should -BeOfType [array]
        $v.StepTimeouts.Count | Should -Be 2
        $v.StepTimeouts['winget apps'] | Should -Be 90
        $v.StepTimeouts['Docker cleanup'] | Should -Be 5
        # It noticed each change by itself.
        $ui.UnsavedCount | Should -Be 7
        $ui.Unsaved.Text | Should -Be '7 unsaved changes'
        "$($ui.Bar.Visibility)" | Should -Be 'Visible'
        $ui.Sections['Schedule'].Count.Text | Should -Be '2 changed'
    }
    It 'reports values that do not fit' {
        Reset-SettingsForm $ui
        Set-TestSetting 'StepTimeouts' @{ 'winget apps' = 'soon' }
        $ui.Editors.PushNotifyUrl.Control.Text = 'ntfy.sh/topic'
        Set-TestSetting 'ScheduleDays' @()
        $ui.Editors.ScheduleTime.Control.Text = '25:00'
        $ui.Editors.TempFileAgeDays.Control.Text = 'x'
        $p = (Get-SettingsFormValues $ui.Editors).Problems
        @($p.Keys) | Sort-Object | Should -Be @('PushNotifyUrl', 'ScheduleDays', 'ScheduleTime', 'StepTimeouts', 'TempFileAgeDays')
        $ui.Editors.StepTimeouts.Control.Children[0].Tag.Step.SelectedItem = $null
        $ui.Editors.StepTimeouts.Control.Children[0].Tag.Minutes.Text = '5'
        (Get-SettingsFormValues $ui.Editors).Problems.StepTimeouts | Should -Be 'has minutes without a step'
        Reset-SettingsForm $ui
    }
    It 'offers the steps to tick for DisabledSteps, keeping names that are not a whole step name' {
        $editor = $ui.Editors.DisabledSteps
        Set-SettingEditor $editor @('Docker', 'Disk cleanup')
        @($editor.Control.Children | ForEach-Object Tag) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup', 'Docker')
        (Read-SettingEditor $editor) | Should -Be @('Disk cleanup', 'Docker')
        $editor.Control.Children[0].IsChecked = $true
        (Get-SettingsFormValues $ui.Editors).Values.DisabledSteps | Should -Be @('winget apps', 'Disk cleanup', 'Docker')
        Set-SettingEditor $editor @()
        @(Read-SettingEditor $editor | ForEach-Object { $_ }).Count | Should -Be 0
    }
    It 'offers the steps to pick for StepTimeouts, and shows the saved ones' {
        $editor = $ui.Editors.StepTimeouts
        Set-SettingEditor $editor @{ 'Old step' = 30; 'winget apps' = 90 }
        $editor.Control.Children.Count | Should -Be 2
        @($editor.Control.Children[1].Tag.Step.Items) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup')
        $editor.Control.Children[0].Tag.Step.Items | Should -Contain 'Old step'
        $v = Read-SettingEditor $editor
        $v['Old step'] | Should -Be 30
        $v['winget apps'] | Should -Be 90
        Invoke-Click $editor.Control.Children[0].FindName('Remove')
        @((Read-SettingEditor $editor).Keys) | Should -Be @('winget apps')
    }
    It 'switches quiet hours off and on, keeping the times' {
        Set-TestSetting 'QuietHours' '23:15-6:45'
        $e = $ui.Editors.QuietHours
        Read-SettingEditor $e | Should -Be '23:15-6:45'
        $e.Switch.IsChecked = $false
        Read-SettingEditor $e | Should -Be ''
        $e.Switch.IsChecked = $true
        Read-SettingEditor $e | Should -Be '23:15-6:45'
        $e.Until.Text = ''
        (Get-SettingsFormValues $ui.Editors).Problems.QuietHours | Should -BeLike 'needs two times*'
    }
    It 'keeps a time typed when the list of times is closed without picking one' {
        $t = New-SettingTimeBox 'Time'
        $list = $t.Root.FindName('List'); $open = $t.Root.FindName('Open')
        # (The list doesn't really open without a window, so closing it is told here.)
        $t.Box.Text = '03:00'
        Invoke-Click $open; $list.SelectedItem = '05:00'; Set-TimeFromList $list
        $t.Box.Text | Should -Be '05:00'
        $t.Box.Text = '03:17'
        Invoke-Click $open; Set-TimeFromList $list
        $t.Box.Text | Should -Be '03:17'
        Invoke-Click $open; $list.SelectedItem = '05:00'; Set-TimeFromList $list
        $t.Box.Text | Should -Be '05:00'
    }
    It 'has a link back to the default only on settings that differ from it' {
        Reset-SettingsForm $ui
        $e = $ui.Editors.WaitWhileInUseMinutes
        "$($e.Reset.Visibility)" | Should -Be 'Collapsed'
        $e.Control.Text = '90'
        "$($e.Reset.Visibility)" | Should -Be 'Visible'
        $e.Reset.Content | Should -Be 'Reset to 120'
        $e.Card.Root.ToolTip | Should -Be 'WaitWhileInUseMinutes in settings.psd1'
        Invoke-Click $e.Reset
        $e.Control.Text | Should -Be '120'
        "$($e.Reset.Visibility)" | Should -Be 'Collapsed'
    }
    It '"Restore all defaults" puts every setting back to settings.psd1, in the window only' {
        Set-TestSetting 'MinFreeSpaceGB' 99
        Set-TestSetting 'DisabledSteps' @('winget apps')
        Invoke-Click $ui.DefaultsButton
        Get-TestChanges | Should -BeNullOrEmpty
        $ui.Note.Text | Should -Be "Defaults set: the same as what's saved."
        $ui.SaveButton.IsEnabled | Should -BeFalse
        # Another saved value: now there is something to save, and the bar says so.
        $values = (Get-SettingsFormValues $ui.Editors).Values
        $values.MinFreeSpaceGB = 99
        Set-SettingsForm $ui $values 'Imported'
        $ui.Note.Text | Should -BeLike 'Imported, not saved yet*'
        $ui.SaveButton.IsEnabled | Should -BeTrue
        Reset-SettingsForm $ui
        [Windows.Automation.AutomationProperties]::GetName($ui.DefaultsButton) | Should -Be 'Restore all defaults'
    }
    It 'explains every setting on its card, in words of its own' {
        foreach ($n in (Get-DefaultSettings).Keys) {
            $card = $SettingCards[$n]
            $card | Should -HaveCount 4 -Because "$n needs a title, a unit and an explanation"
            $card[3].Length | Should -BeGreaterThan 20 -Because $n
            # Not in the words of the settings file.
            $card[3] -cmatch '\$true|\$false|settings\.psd1' | Should -BeFalse -Because $n
            foreach ($other in (Get-DefaultSettings).Keys) { if ($other -notin 'Notifications') { $card[3] -cmatch "\b$other\b" | Should -BeFalse -Because "$n shouldn't use the name $other" } }
        }
        # A number says what 0 does, except where a card says it another way or 0 isn't allowed.
        foreach ($n in (Get-DefaultSettings).Keys) {
            if ((Get-SettingKind $n) -eq 'int' -and -not (Test-SettingValue $n 0) -and $n -notin 'RestartDelayMinutes', 'FolderGrowthMinGB') { $SettingCards[$n][3] | Should -Match '\b0\b' -Because $n }
        }
    }
    It 'says a default in words, not the way the file writes it' {
        Get-SettingValueText $ui.Editors.ScheduleDays | Should -Be 'Sunday'
        Get-SettingValueText $ui.Editors.ScheduleWakePC | Should -Be 'On'
        Get-SettingValueText $ui.Editors.RestartWhenNeeded | Should -Be 'Just say so'
        Get-SettingValueText $ui.Editors.WingetExclude | Should -Be 'none'
        Get-SettingValueText $ui.Editors.StepTimeouts | Should -Be 'none'
        Get-SettingValueText $ui.Editors.UnusedAppDays | Should -Be '90'
    }
    It 'has a "Clean up now" button at the end of the Cleanup section' {
        $ui.CleanupButton.Content | Should -Be 'Clean up now...'
        $last = @($ui.Sections['Cleanup'].Panel.Children)[-1]
        $last.IsAncestorOf($ui.CleanupButton) | Should -BeTrue
    }
    It 'treats a value written another way as the same, and a capital in an address as a change' {
        $current = Read-Settings $main $null
        $current.ScheduleTime = '3:00'; $current.ScheduleDays = @('sunday'); $current.PushNotifyUrl = 'https://ntfy.sh/a'
        $other = New-SettingsForm (Get-SettingsHelp $main) $current $base $stepNames
        $other.UnsavedCount | Should -Be 0
        $other.Editors.ScheduleTime.Control.Text | Should -Be '03:00'
        Show-SettingsSection $other 'Reports and alerts'
        $other.Editors.PushNotifyUrl.Control.Text = 'https://ntfy.sh/A'
        $other.UnsavedCount | Should -Be 1
        $other.Close = $true; $other.Window.Close()
    }
    It 'saves, with the values of sections never opened, and asks about unsaved changes on closing' {
        $current = Read-Settings $main $null
        $current.UnusedAppsIgnore = @('7-Zip'); $current.StepTimeouts = @{ 'Old step' = 30 }; $current.DisabledSteps = @('Docker')
        $w = New-SettingsForm (Get-SettingsHelp $main) $current $base $stepNames
        $w.LocalPath = Join-Path $TestTemp 'window.local.psd1'
        $script:answers = @(); $script:reply = 'Cancel'
        Mock Show-Message { $script:answers += "$($Parts[1])"; $script:reply }
        Confirm-SettingsClose $w | Should -BeTrue
        $script:answers.Count | Should -Be 0
        $w.Editors.ScheduleTime.Control.Text = 'late'
        Confirm-SettingsClose $w | Should -BeFalse
        $script:answers[-1] | Should -BeLike 'Save your changes?*1 setting changed*'
        $script:reply = 'Yes'
        Confirm-SettingsClose $w | Should -BeFalse
        $script:answers[-1] | Should -BeLike "Please fix these first:*- Time: must be a time like '03:00'"
        Test-Path $w.LocalPath | Should -BeFalse
        $script:reply = 'No'
        Confirm-SettingsClose $w | Should -BeTrue
        Test-Path $w.LocalPath | Should -BeFalse
        $script:reply = 'Yes'
        $w.Editors.ScheduleTime.Control.Text = '05:30'
        Confirm-SettingsClose $w | Should -BeTrue
        $w.UnsavedCount | Should -Be 0
        $back = Read-Settings $main $w.LocalPath
        $SettingProblems | Should -BeNullOrEmpty
        $back.ScheduleTime | Should -Be '05:30'
        $back.UnusedAppsIgnore | Should -Be @('7-Zip')
        $back.StepTimeouts['Old step'] | Should -Be 30
        $back.DisabledSteps | Should -Be @('Docker')
        (Get-Content $w.LocalPath | Where-Object { $_ -match ' = ' }).Count | Should -Be 4
        $w.Window.Close()
    }
    Context 'what is made after the window opens' {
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
            $file = Join-Path $TestTemp 'every.local.psd1'
            [void](Save-LocalSettings $file $other $base)
            function New-EveryForm {
                $w = New-SettingsForm (Get-SettingsHelp $main) (Read-Settings $main $file) $base -StepRoot 'here'
                $w.MakeNext = [Action]{ }
                $w.MainPath = $main; $w.LocalPath = Join-Path $TestTemp "every-$(Get-Random).psd1"; Copy-Item $file $w.LocalPath
                $w
            }
            function Get-Differences([string]$Path) { $now = Read-Settings $main $Path; @($other.Keys | Where-Object { (ConvertTo-SettingText $now[$_]) -cne (ConvertTo-SettingText $other[$_]) }) }
            # As when the open window has nothing to do: until every card is made.
            function Add-AllSettingCards($Ui) {
                foreach ($i in 0..($Ui.Editors.Count + 1)) { Add-NextSettingCard $Ui }
            }
        }
        BeforeEach { Mock Get-StepNames { 'winget apps', 'Docker cleanup', 'Disk cleanup' }; Mock Write-WindowError { }; Mock Show-Message { throw "asked: $($Parts[1])" } }
        AfterEach { $w.Close = $true; $w.Window.Close(); Should -Invoke Write-WindowError -Times 0 -Exactly }

        It 'saves every setting as it was, except the one changed, when only the first section was opened' {
            Get-Differences $file | Should -BeNullOrEmpty
            $w = New-EveryForm
            @($w.Editors.Values | Where-Object { -not $_.Changed }) | Should -BeNullOrEmpty
            @($w.Editors.Values | Where-Object { $_.Control }).Count | Should -BeLessThan 12
            $w.Editors.ScheduleTime.Control.Text = '05:30'
            $w.UnsavedCount | Should -Be 1
            Save-SettingsForm $w | Should -BeTrue
            Get-Differences $w.LocalPath | Should -Be @('ScheduleTime')
            (Read-Settings $main $w.LocalPath).ScheduleTime | Should -Be '05:30'
        }
        It 'does the same once all cards are made, and takes making them for no change' {
            $w = New-EveryForm
            Add-AllSettingCards $w
            @($w.Editors.Values | Where-Object { -not $_.Control }) | Should -BeNullOrEmpty
            $w.CleanupButton | Should -BeNullOrEmpty   # that card starts measuring: only when it's shown
            $w.UnsavedCount | Should -Be 0
            Update-SettingsView $w
            $w.UnsavedCount | Should -Be 0
            @($w.Editors.Values | Where-Object { "$($_.Reset.Visibility)" -ne 'Visible' }) | Should -BeNullOrEmpty
            $w.Editors.MinFreeSpaceGB.Control.Text = '77'
            Save-SettingsForm $w | Should -BeTrue
            Get-Differences $w.LocalPath | Should -Be @('MinFreeSpaceGB')
        }
        It 'saves without the file read again (an export) every value too' {
            $w = New-EveryForm
            $values = (Get-SettingsFormValues $w.Editors).Values
            @($other.Keys | Where-Object { (ConvertTo-SettingText $values[$_]) -cne (ConvertTo-SettingText $other[$_]) }) | Should -BeNullOrEmpty
        }
        It 'keeps what was typed when the rest is made, and imports into cards made and not made' {
            $w = New-EveryForm
            $w.Editors.ScheduleTime.Control.Text = '06:45'
            Add-NextSettingCard $w; Add-NextSettingCard $w
            Read-SettingEditor $w.Editors.ScheduleTime | Should -Be '06:45'
            $w.UnsavedCount | Should -Be 1
            Set-SettingsForm $w $base 'Imported'
            Add-AllSettingCards $w
            $r = Get-SettingsFormValues $w.Editors
            $r.Problems.Count | Should -Be 0
            @($base.Keys | Where-Object { (ConvertTo-SettingText $r.Values[$_]) -cne (ConvertTo-SettingText $base[$_]) }) | Should -BeNullOrEmpty
        }
        It 'reads the names of the steps once, and only when it needs them' {
            $w = New-SettingsForm (Get-SettingsHelp $main) $base $base -StepRoot 'here'
            Should -Invoke Get-StepNames -Times 0 -Exactly
            [void](Get-SettingsFormValues $w.Editors)
            Should -Invoke Get-StepNames -Times 0 -Exactly
            foreach ($s in @($w.Sections.Keys)) { Show-SettingsSection $w $s }
            @($w.Editors.DisabledSteps.Control.Children | ForEach-Object Tag) | Should -Be @('winget apps', 'Docker cleanup', 'Disk cleanup')
            Should -Invoke Get-StepNames -Times 1 -Exactly -ParameterFilter { $Root -eq 'here' }
            Should -Invoke Get-StepNames -Times 1 -Exactly
        }
    }
    It 'asks to apply a schedule that changed after saving, with admin rights, and only then' {
        $folder = Join-Path $TestTemp 'show'
        [void](New-Item -ItemType Directory -Force $folder)
        Copy-Item $main $folder
        $script:edit = @{}; $script:asked = @()
        Mock Get-StepNames { 'winget apps' }
        Mock Get-ScheduledTask { }
        Mock Test-IsAdmin { $false }
        Mock Restart-Elevated { }
        Mock Write-Host { }
        Mock Show-Message { $script:asked += "$($Parts[0])"; 'Yes' }
        Mock Show-UiWindow {
            foreach ($k in $script:edit.Keys) { Set-SettingEditor $Ui.Editors[$k] $script:edit[$k] }
            Update-SettingsView $Ui
            if ($script:edit.Count) { [void](Save-SettingsForm $Ui) }
            $Ui.Close = $true; $Ui.Window.Close()
        }
        Show-SettingsWindow $folder
        $script:edit = @{ TempFileAgeDays = 9 }
        Show-SettingsWindow $folder
        $script:asked.Count | Should -Be 0
        $script:edit = @{ ScheduleTime = '04:00' }
        Show-SettingsWindow $folder
        $script:asked | Should -Be @('Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)')
        Should -Invoke Restart-Elevated -Times 1 -Exactly -ParameterFilter { $Options.Schedule -and $ScriptPath -eq (Join-Path $folder 'update.ps1') }
        (Read-Settings $main (Join-Path $folder 'settings.local.psd1')).TempFileAgeDays | Should -Be 9
    }
    Context 'as a page of the main window' {
        BeforeAll {
            # Opens the settings in $menu and does each of $Steps ({ param($w) }: the settings' $ui) once the one before is
            # done; then they are closed, if they weren't yet. $script:asked: the questions, answered with $script:reply.
            function Show-TestPage([scriptblock[]]$Steps) {
                $script:asked = @(); $script:wrong = @()
                $script:todo = New-Object Collections.Queue
                foreach ($s in $Steps) { $script:todo.Enqueue($s) }
                $script:next = [Action]{
                    $w = $menu.View
                    if (-not $w) { return }
                    if (-not $script:todo.Count) { $script:reply = 'No'; $w.Window.Close(); return }
                    try { & $script:todo.Dequeue() $w } catch { $script:wrong += "$_ $(@($_.ScriptStackTrace -split "`n")[3])" }
                    [void]$menu.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, $script:next)
                }
                [void]$menu.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, $script:next)
                Show-SettingsWindow $folder
                $script:wrong | Should -BeNullOrEmpty
                $menu.View | Should -BeNullOrEmpty
            }
            function Get-Saved([string]$Name) { (Read-Settings $main (Join-Path $folder 'settings.local.psd1'))[$Name] }
            $wasSettings = $Run.Settings
        }
        BeforeEach {
            $folder = Join-Path $TestTemp "page-$(Get-Random)"
            [void](New-Item -ItemType Directory -Force $folder)
            Copy-Item $main $folder
            Mock Get-StepNames { 'winget apps', 'Docker cleanup', 'Disk cleanup' }
            Mock Get-ScheduledTask { }
            Mock Test-IsAdmin { $true }
            Mock Register-UpdateTask { }
            Mock Write-Host { }
            Mock Write-WindowError { $script:wrong += "$args $Where $What" }
            Mock Update-MenuForm { }
            Mock Get-StepStamp { 'same' }
            Mock Show-Message { $script:asked += "$(@($Parts | Where-Object { $_ -is [string] })[0])"; $script:reply }
            $script:reply = 'Cancel'
            $menu = New-MenuForm $folder
            Mock Show-UiWindow { Show-UiView $Ui $menu }
        }
        AfterEach { $menu.Window.Close(); $Run.Settings = $wasSettings }

        It 'is marked at the left while it is open, without a line to go back' {
            Show-TestPage @(
                {
                    $menu.Buttons['settings'].IsChecked | Should -BeTrue
                    $menu.Nav['Home'].IsChecked | Should -BeFalse
                    "$($menu.ViewBack.Visibility)" | Should -Be 'Collapsed' })
            $menu.Buttons['settings'].IsChecked | Should -BeFalse
            $menu.Nav['Home'].IsChecked | Should -BeTrue
            $script:asked | Should -BeNullOrEmpty
        }
        It 'saves and stays, says so, and saves again without losing anything, cards made or not' {
            $other = @{ UnusedAppsIgnore = @('7-Zip'); StepTimeouts = @{ 'Old step' = 30 }; DisabledSteps = @('Docker'); PushNotifyUrl = 'https://ntfy.sh/Abc'; MinFreeSpaceGB = 33; KeepPackages = @('one') }
            $values = Read-Settings $main $null
            foreach ($k in $other.Keys) { $values[$k] = $other[$k] }
            [void](Save-LocalSettings (Join-Path $folder 'settings.local.psd1') $values (Read-Settings $main $null))
            Show-TestPage @(
                { param($w)
                    $w.MakeNext = [Action]{ }
                    $w.Editors.MinFreeSpaceGB.Card | Should -BeNullOrEmpty
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '90'
                    $w.Unsaved.Text | Should -Be '1 unsaved change'
                    Invoke-Click $w.SaveButton
                    $w.Gone | Should -BeFalse
                    $w.Unsaved.Text | Should -Be 'Saved'
                    "$($w.Bar.Visibility) $($w.SaveButton.Visibility) $($w.UndoButton.Visibility)" | Should -Be 'Visible Collapsed Collapsed'
                    Get-Saved 'WaitWhileInUseMinutes' | Should -Be 90
                    $Run.Settings.WaitWhileInUseMinutes | Should -Be 90   # what the main window works with
                    Should -Invoke Update-MenuForm }
                { param($w)
                    # A list elsewhere adds to the file meanwhile.
                    [void](Add-LocalSettingItems $folder 'KeepPackages' @('two'))
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '80'
                    "$($w.SaveButton.Visibility) $($w.Unsaved.Text)" | Should -Be 'Visible 1 unsaved change'
                    Invoke-Click $w.SaveButton
                    Show-SettingsSection $w 'What gets updated'
                    "$($w.Bar.Visibility)" | Should -Be 'Collapsed' }
                { param($w)
                    @(Read-SettingEditor $w.Editors.KeepPackages | ForEach-Object { $_ }) | Should -Be @('one', 'two')
                    Set-SettingEditor $w.Editors.KeepPackages @('one', 'two', 'three'); Update-SettingsView $w
                    Invoke-Click $w.SaveButton })
            $script:asked | Should -BeNullOrEmpty
            Get-Saved 'WaitWhileInUseMinutes' | Should -Be 80
            Get-Saved 'KeepPackages' | Should -Be @('one', 'two', 'three')
            Get-Saved 'StepTimeouts' | ForEach-Object { $_['Old step'] } | Should -Be 30
            foreach ($k in 'UnusedAppsIgnore', 'DisabledSteps', 'PushNotifyUrl', 'MinFreeSpaceGB') { Get-Saved $k | Should -Be $other[$k] }
            @(Get-Content (Join-Path $folder 'settings.local.psd1') | Where-Object { $_ -match ' = ' }).Count | Should -Be 7
        }
        It 'puts everything back with Discard, and stays' {
            Show-TestPage @(
                { param($w)
                    $w.MakeNext = [Action]{ }
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '90'
                    Invoke-Click $w.SaveButton
                    $values = Read-Settings $main $null; $values.MinFreeSpaceGB = 99; $values.StepTimeouts = @{ x = 5 }
                    Set-SettingsForm $w $values 'Imported'
                    $w.Editors.ScheduleTime.Control.Text = 'late'
                    $w.UnsavedCount | Should -Be 4
                    $w.Note.Text | Should -BeLike "*Discard doesn't."
                    "$($w.UndoButton.Visibility) $($w.CancelButton.Visibility)" | Should -Be 'Visible Collapsed'
                    Invoke-Click $w.UndoButton
                    $w.UnsavedCount | Should -Be 0
                    "$($w.Bar.Visibility)" | Should -Be 'Collapsed'
                    $w.Editors.ScheduleTime.Control.Text | Should -Be '03:00'
                    $w.Editors.WaitWhileInUseMinutes.Control.Text | Should -Be '90'
                    Read-SettingEditor $w.Editors.MinFreeSpaceGB | Should -Be (Read-Settings $main $null).MinFreeSpaceGB
                    (Read-SettingEditor $w.Editors.StepTimeouts).Count | Should -Be 0 })
            $script:asked | Should -BeNullOrEmpty
        }
        It 'asks once before another page, and stays marked when told to stay' {
            Show-TestPage @(
                { param($w)
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '90'
                    $menu.Nav['Reports'].IsChecked = $true; Invoke-Click $menu.Nav['Reports']   # as a real click does
                    $w.Gone | Should -BeFalse
                    $script:asked.Count | Should -Be 1
                    $script:asked[0] | Should -BeLike 'Save your changes?*'
                    $menu.Page | Should -Be 'Home'
                    $menu.Buttons['settings'].IsChecked | Should -BeTrue
                    $menu.Nav['Reports'].IsChecked | Should -BeFalse
                    Invoke-Click $menu.Nav['Home']
                    $script:asked.Count | Should -Be 1
                    $script:reply = 'No'
                    $menu.Nav['Home'].IsChecked = $true   # a screen reader: the page under it, without a click
                    $w.Gone | Should -BeTrue })
            $script:asked.Count | Should -Be 2
            $menu.Nav['Home'].IsChecked | Should -BeTrue
            Test-Path (Join-Path $folder 'settings.local.psd1') | Should -BeFalse
        }
        It 'asks before a run that is started meanwhile, and when the main window closes' {
            Mock Invoke-MenuItem { }
            Show-TestPage @(
                { param($w)
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '90'
                    Invoke-MenuKey $menu 'update'
                    $script:asked.Count | Should -Be 1
                    Should -Invoke Invoke-MenuItem -Times 0 -Exactly
                    Close-UiViews $menu | Should -BeFalse
                    $script:asked.Count | Should -Be 2
                    $script:reply = 'Yes'
                    Close-UiViews $menu | Should -BeTrue })
            Get-Saved 'WaitWhileInUseMinutes' | Should -Be 90
        }
        It 'asks to apply a changed schedule right after saving, also when it is saved on leaving, and once' {
            $script:reply = 'Yes'
            Show-TestPage @(
                { param($w)
                    $w.Editors.ScheduleTime.Control.Text = '04:00'
                    Invoke-Click $w.SaveButton
                    $script:asked | Should -Be @('Scheduled runs are off. Turn them on with this schedule now? (Windows asks for admin rights.)')
                    Should -Invoke Register-UpdateTask -Times 1 -Exactly -ParameterFilter { $Settings.ScheduleTime -eq '04:00' }
                    $w.Editors.WaitWhileInUseMinutes.Control.Text = '90'
                    Invoke-Click $w.SaveButton
                    $script:asked.Count | Should -Be 1 }
                { param($w)
                    $w.Editors.ScheduleTime.Control.Text = '05:00'
                    $w.Window.Close()
                    $w.Gone | Should -BeTrue })
            $script:asked.Count | Should -Be 3
            Should -Invoke Register-UpdateTask -Times 1 -Exactly -ParameterFilter { $Settings.ScheduleTime -eq '05:00' }
        }
        It 'opens from its button at the left, once for a click' {
            Mock Invoke-MenuItem { Show-SettingsWindow $folder }
            Mock Get-UpdateTask { }; Mock Test-Shortcut { $false }
            $script:seen = 0
            $menu.Search.Text = 'driver'
            $menu.Buttons['settings'].IsChecked = $true; Invoke-Click $menu.Buttons['settings']
            $frame = New-Object Windows.Threading.DispatcherFrame
            $look = New-Object Windows.Threading.DispatcherTimer
            $look.Interval = [timespan]::FromMilliseconds(50)
            $look.add_Tick({ if ($menu.View) { $script:seen++; $menu.View.Window.Close() } elseif ($script:seen) { $look.Stop(); $frame.Continue = $false } })
            $look.Start()
            [Windows.Threading.Dispatcher]::PushFrame($frame)
            $script:seen | Should -Be 1
            $menu.Search.Text | Should -Be ''
            $menu.Nav['Home'].IsChecked | Should -BeTrue
        }
    }
    It 'gets the steps from the steps folder, in the order they run' {
        $names = Get-StepNames $RepoRoot
        $names[0] | Should -Be 'Self-update'
        $names[1] | Should -Be 'Restore point'
        $names | Should -Contain 'winget apps'
    }
    It 'labels <Name> as "<Label>"' -ForEach @(
        @{ Name = 'MinFreeSpaceGB'; Label = 'Min free space GB' }
        @{ Name = 'ScheduleWakePC'; Label = 'Schedule wake PC' }
        @{ Name = 'WindowsUpdateSkipKBs'; Label = 'Windows update skip KBs' }
    ) { Get-SettingLabel $Name | Should -Be $Label }
}

Describe 'Menu' {
    It 'offers to turn the schedule <Word> when it is <State>' -ForEach @(
        @{ Scheduled = $true;  State = 'on';  Word = 'off'; Action = 'Unschedule' }
        @{ Scheduled = $false; State = 'off'; Word = 'on';  Action = 'Schedule' }
    ) {
        $item = Get-MenuItems $Scheduled | Where-Object Key -eq 'schedule'
        $item.Label | Should -BeLike "*$Word"
        $item.Action | Should -Be $Action
    }
    It 'offers to <Desktop> the desktop shortcut and <Tray> the tray icon' -ForEach @(
        @{ HasDesktop = $true; HasTray = $false; Desktop = 'Remove'; Tray = 'Show'; Actions = @('NoDesktop', 'Tray') }
        @{ HasDesktop = $false; HasTray = $true; Desktop = 'Add'; Tray = 'Stop'; Actions = @('Desktop', 'NoTray') }
    ) {
        $items = Get-MenuItems $false $HasDesktop $HasTray
        ($items | Where-Object Key -eq 'desktop').Label | Should -BeLike "$Desktop*"
        ($items | Where-Object Key -eq 'tray').Label | Should -BeLike "$Tray*"
        @(($items | Where-Object Key -eq 'desktop').Action, ($items | Where-Object Key -eq 'tray').Action) | Should -Be $Actions
    }
    It 'has unique keys, and every entry has a page, a label, help and something to do' {
        $items = @(Get-MenuItems $false)
        @($items.Key | Select-Object -Unique).Count | Should -Be $items.Count
        foreach ($i in $items) {
            $i.Page | Should -BeIn (@(Get-MenuPages | ForEach-Object { $_.Name }) + 'Settings')
            $i.Label | Should -Not -BeNullOrEmpty
            $i.Help | Should -Not -BeNullOrEmpty
            ($i.ContainsKey('Args') -or $i.Action) | Should -BeTrue
        }
    }
    It 'sums up the last run: <Show>' -ForEach @(
        @{ Show = 'all OK'; Rows = @(@{ Run = '2026-12-01 03:00'; Step = 'Old'; Status = 'FAILED (x)' }, @{ Run = '2026-12-02 03:00'; Step = 'A'; Status = 'OK' }, @{ Run = '2026-12-02 03:00'; Step = 'B'; Status = 'OK' })
           Text = 'Last run: 2026-12-02 03:00 - all 2 steps OK.' }
        @{ Show = 'warnings'; Rows = @(@{ Run = '2026-12-02 03:00'; Step = 'npm'; Status = 'OK (warnings)' })
           Text = 'Last run: 2026-12-02 03:00 - OK, with warnings in npm.' }
        @{ Show = 'failures'; Rows = @(@{ Run = '2026-12-02 03:00'; Step = 'npm'; Status = 'OK (warnings)' }, @{ Run = '2026-12-02 03:00'; Step = 'pip'; Status = 'FAILED (exit code 1)' })
           Text = 'Last run: 2026-12-02 03:00 - 1 step(s) failed: pip.' }
        @{ Show = 'no runs'; Rows = @(); Text = 'Last run: none yet.' }
    ) {
        Get-LastRunText @($Rows | ForEach-Object { [pscustomobject]$_ }) | Should -Be $Text
    }
    Context 'the window' {
        BeforeAll {
            Mock Get-UpdateTask { }
            Mock Get-UpdateTaskStatus { 'Not scheduled.' }
            Mock Test-Shortcut { $false }
            Mock Test-RunInProgress { $false }
            Mock Get-RunHistory { [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'pip'; Status = 'FAILED (x)' } }
            Mock Start-CleanupSizes { @{ Fake = $true } }
            Mock Receive-CleanupSizes { $null }
            Mock Get-DiskSpace { @{ Drive = $env:SystemDrive; Label = 'Windows'; FreeGB = 100; SizeGB = 400 } }
            Mock Get-DriverBackupsText { 'Driver backups: 2, 5.0 GB (the newest from 2026-12-02).' }
            function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
            $ui = New-MenuForm $RepoRoot
            Initialize-MenuPage $ui
            Update-MenuForm $ui
        }
        AfterAll { $ui.Window.Close() }
        It 'lists every step to tick, each once, under Updates, Checks and Cleanup' {
            @($ui.Steps.Keys) | Sort-Object | Should -Be (Get-StepNames $RepoRoot | Sort-Object)
            $groups = Get-StepGroups @(@{ Name = 'a'; File = '010-a.ps1' }, @{ Name = 'b'; File = '800-b.ps1' }, @{ Name = 'c'; File = '900-c.ps1' }, @{ Name = 'mine'; File = 'mine.ps1' })
            @($groups | ForEach-Object { "$($_.Name): $($_.Steps -join ',')" }) | Should -Be @('Updates: a,mine', 'Checks: b', 'Cleanup: c')
            @($groups | Where-Object { -not $_.About }) | Should -BeNullOrEmpty
        }
        It 'says what each step does, under its name' {
            foreach ($s in $ui.Steps.Keys) {
                $lines = @($ui.Steps[$s].Content.Children | ForEach-Object Text)
                $lines[0] | Should -Be $s
                $lines[1] | Should -Not -BeNullOrEmpty -Because $s
                $lines[1] | Should -Not -BeLike 'A step of your own*' -Because $s
            }
            Get-StepHelp 'pip (Python 3.15)' | Should -Be $StepHelp['pip']
            Get-StepHelp 'Mine' 'mine.ps1' | Should -Be 'A step of your own (steps\mine.ps1)'
        }
        It 'has the pages at the left, and shows the one clicked' {
            @($ui.Nav.Keys) | Sort-Object | Should -Be ('Clean up', 'Fix and go back', 'Home', 'Reports', 'This tool', 'Update')
            Invoke-Click $ui.Nav['Reports']
            @($ui.Pages.Keys | Where-Object { "$($ui.Pages[$_].Visibility)" -eq 'Visible' }) | Should -Be @('Reports')
            $ui.Nav['Update'].IsChecked = $true   # picked without a click
            $ui.Page | Should -Be 'Update'
            Set-MenuPage $ui 'Home'
            $ui.Nav['Home'].IsChecked | Should -BeTrue
            $ui.Nav['Reports'].IsChecked | Should -BeFalse
        }
        It 'has something to click for every entry, and the switches show the current state' {
            @($ui.Buttons.Keys) | Sort-Object | Should -Be @(Get-MenuItems $false | ForEach-Object Key | Sort-Object)
            $ui.Buttons['schedule'].IsChecked | Should -BeFalse
            $ui.Buttons['schedule'].ToolTip | Should -BeLike 'Turn the scheduled runs on. Update by itself*'
            $ui.Buttons['tray'].IsChecked | Should -BeFalse
            $ui.Buttons['tray'].ToolTip | Should -BeLike 'Show the tray icon. *'
        }
        It 'turns a switch, with what a click does next, when its state changes' {
            Mock Get-UpdateTask { @{ State = 'Ready' } }
            Update-MenuForm $ui
            $ui.Buttons['schedule'].IsChecked | Should -BeTrue
            $ui.Buttons['schedule'].ToolTip | Should -BeLike 'Turn the scheduled runs off. Stop updating by itself*'
        }
        It 'does what an entry says when it is clicked, with the steps ticked, and shows its message' {
            Mock Invoke-MenuItem { 'Said so.' }
            Mock Show-Message { 'OK' }
            $ui.Steps['winget apps'].IsChecked = $true
            Invoke-Click $ui.Buttons['only']
            Should -Invoke Invoke-MenuItem -Times 1 -Exactly -ParameterFilter { $Item.Key -eq 'only' -and "$Steps" -eq 'winget apps' }
            Should -Invoke Show-Message -Times 1 -Exactly -ParameterFilter { $Parts[1] -eq 'Said so.' }
            $ui.Steps['winget apps'].IsChecked = $false
        }
        It 'keeps the schedule''s switch where it was clicked to until the schedule changed' {
            Mock Invoke-MenuItem { }
            $ui.Buttons['schedule'].IsChecked = $true   # as a screen reader does: no click
            Should -Invoke Invoke-MenuItem -Times 1 -Exactly -ParameterFilter { $Item.Key -eq 'schedule' -and $Item.Action -eq 'Schedule' }
            $ui.Buttons['schedule'].IsChecked | Should -BeTrue
            $ui.Pending['schedule'].Until = (Get-Date).AddSeconds(-1)   # it didn't happen
            Update-MenuForm $ui
            $ui.Buttons['schedule'].IsChecked | Should -BeFalse
        }
        It 'does nothing by itself while it closes, when a switch would change' {
            Mock Invoke-MenuItem { }
            Mock Test-Shortcut { $true }
            $new = New-MenuForm $RepoRoot
            try {
                Initialize-MenuPage $new
                Update-MenuForm $new -HomeOnly
                $data = Get-MenuData $new
                $new.Window.Content = New-Object Windows.Controls.StackPanel; $new.Leaving = $true   # as Show-UiFarewell does
                Update-MenuForm $new
                $new.Buttons['desktop'].IsChecked | Should -BeFalse
                Set-MenuView $new $data   # not even when it is shown after all
                $new.Buttons['desktop'].IsChecked | Should -BeTrue
                Should -Invoke Invoke-MenuItem -Times 0 -Exactly
            } finally { $new.Window.Close() }
        }
        It 'offers to update the ticked steps, on their page' {
            $ui.Steps['winget apps'].IsChecked = $true; $ui.Steps['WSL'].IsChecked = $true
            Set-MenuPage $ui 'Update'
            "$($ui.Bar.Visibility)" | Should -Be 'Visible'
            $ui.Ticked.Text | Should -Be '2 steps ticked'
            Set-MenuPage $ui 'Home'
            "$($ui.Bar.Visibility)" | Should -Be 'Collapsed'
            Invoke-Click $ui.ClearTicks
            @(Get-MenuTicks $ui).Count | Should -Be 0
        }
        It 'shows the last run, with its failures, and the schedule' {
            $ui.LastRun.ToolTip | Should -Be 'Last run: 2026-12-02 03:00 - 1 step(s) failed: pip.'
            $ui.LastRun.Text | Should -BeLike 'Last run * at 03:00. 1 step.'
            $ui.Status.Text | Should -BeLike 'Off: updates run only when you start them.*'
            $ui.Backups.Text | Should -BeLike 'Driver backups: 2*'
        }
        It 'fills in Home alone for its first picture, and the other pages when one is opened or the window is drawn' {
            Mock Get-MenuFacts { @{ unused = '7 apps' } }
            Mock Get-StepTips { @{ 'winget apps' = 'Last run: fine.' } }
            Mock Start-CleanupSizes { @{ Fake = $true } }
            $new = New-MenuForm $RepoRoot
            try {
                Initialize-MenuPage $new
                Update-MenuForm $new -HomeOnly
                $new.Headline.Text | Should -Be $ui.Headline.Text
                $new.LastRun.ToolTip | Should -Be $ui.LastRun.ToolTip
                $new.HomeShown | Should -Be $ui.HomeShown   # nothing of it changes afterwards
                Should -Invoke Get-MenuFacts -Times 0 -Exactly
                Should -Invoke Get-StepTips -Times 0 -Exactly
                Should -Invoke Start-CleanupSizes -Times 0 -Exactly
                $home1 = $new.HomeBody.Children[0]
                Set-MenuPage $new 'Clean up'
                $new.Facts['unused'].Text | Should -Be '7 apps'
                $new.Steps['winget apps'].ToolTip | Should -Be 'Last run: fine.'
                $new.Status.Text | Should -BeLike 'Off: *'
                $new.Backups.Text | Should -BeLike 'Driver backups: 2*'
                Should -Invoke Start-CleanupSizes -Times 1 -Exactly
                [object]::ReferenceEquals($home1, $new.HomeBody.Children[0]) | Should -BeTrue
                Set-MenuPage $new 'Reports'
                Should -Invoke Get-StepTips -Times 1 -Exactly   # and not again
            } finally { $new.Window.Close() }
        }
        It 'says at the top of Home that this version is new, until that is hidden' {
            Mock Get-VersionNotice { @{ Kind = 'updated'; Title = 'This is version 9'; Help = 'x' } }
            Mock Set-VersionSeen { }
            Update-MenuForm $ui
            $ui.Notice.Children.Count | Should -Be 1
            $hide = $ui.Notice.Children[0].Child.Children | Where-Object { $_ -is [Windows.Controls.StackPanel] -and $_.Orientation -eq 'Horizontal' } | ForEach-Object { $_.Children } | Where-Object { $_ -is [Windows.Controls.Button] } | Select-Object -Last 1
            Invoke-Click $hide
            Should -Invoke Set-VersionSeen -Times 1 -Exactly
            $ui.Notice.Children.Count | Should -Be 0
        }
        It 'says when a run is going on, how far it is, and starts no other' {
            Mock Test-RunInProgress { $true }
            Mock Get-RunProgress { $null }
            Update-MenuForm $ui
            $ui.Headline.Text | Should -Be 'A run is going on'
            Mock Get-RunProgress { [pscustomobject]@{ Step = 'winget apps'; Number = 7; Total = 41; StepStarted = (Get-Date).ToString('s') } }
            Update-MenuForm $ui
            $ui.Headline.Text | Should -Be 'Running: winget apps'
            $ui.RunCards.Count | Should -Be 2
            foreach ($c in $ui.RunCards) {
                "$($c.Root.Visibility)" | Should -Be 'Visible'
                $c.Text.Text | Should -Be 'Step 7 of 41, winget apps (just started)'
                $c.Note.Text | Should -BeLike "This step: your installed apps*Show the run says more."
                $c.Progress.Value | Should -Be 7
                $c.Stop.IsEnabled | Should -BeTrue
            }
            @($ui.Runners | Where-Object IsEnabled) | Should -BeNullOrEmpty
            Mock Test-RunInProgress { $false }
            Update-MenuForm $ui
            @($ui.Runners | Where-Object { -not $_.IsEnabled }) | Should -BeNullOrEmpty
            $ui.Buttons['stop'].IsEnabled | Should -BeFalse
            "$($ui.RunCards[0].Root.Visibility)" | Should -Be 'Collapsed'
        }
        It 'shows how much space the cleanup items take up once measured, and measures again after a run' {
            $ui.Cleanup = @{ Job = $null; Total = $null; Free = $null; Due = $true }
            Mock Start-CleanupSizes { @{ Fake = $true } }
            Update-MenuCleanup $ui $false
            Should -Invoke Start-CleanupSizes -Times 1 -Exactly
            $ui.Helps['cleanup'].Text | Should -BeLike '*Measuring how much space*'
            $ui.Facts['cleanup'].Text | Should -Be 'Measuring...'
            Mock Receive-CleanupSizes { , @([pscustomobject]@{ Name = 'Recycle Bin'; Bytes = 8GB; Freeable = 1GB }) }
            Update-MenuCleanup $ui $false
            $ui.Helps['cleanup'].Text | Should -BeLike "*take up $(Format-Size 8GB) (Recycle Bin $(Format-Size 8GB))."
            $ui.Facts['cleanup'].Text | Should -Be "Frees about $(Format-Size 1GB)"
            $ui.Cleanup.Job | Should -BeNullOrEmpty
            Update-MenuCleanup $ui $true    # a run goes on...
            Update-MenuCleanup $ui $false   # ...and finishes
            Should -Invoke Start-CleanupSizes -Times 2 -Exactly
        }
        It 'finds entries by their words, and goes back to the page when the search is cleared' {
            @(Find-MenuItems 'old driver' | ForEach-Object Key) | Should -Contain 'olddrivers'
            # Everyday words.
            foreach ($w in @('slow', 'startup'), @('disk full', 'cleanup'), @('undo', 'undo'), @('phone', 'settings'), @('uninstall', 'unused')) { @(Find-MenuItems $w[0] | ForEach-Object Key) | Should -Contain $w[1] }
            $ui.Search.Text = 'driver'
            "$($ui.Found.Visibility)" | Should -Be 'Visible'
            "$($ui.Pages['Home'].Visibility)" | Should -Be 'Collapsed'
            @($ui.Found.Children | ForEach-Object Tag) | Should -Contain 'olddrivers'
            foreach ($i in Get-MenuItems $false) { Test-MenuOpens $i | Should -Be ($i.Key -in 'unused', 'duplicates', 'biggest', 'olddrivers', 'cleanups', 'report', 'history', 'month', 'reports', 'compare', 'logs', 'undo', 'restore', 'reinstall', 'startup', 'settings', 'whatsnew', 'extra', 'unmanaged') -Because $i.Key }
            $ui.Search.Text = 'no such words here xyz'
            $ui.Found.Children[0].Text | Should -Be 'Nothing found'
            $ui.Search.Text = ''
            "$($ui.Pages['Home'].Visibility)" | Should -Be 'Visible'
        }
        It 'opens a window found, but only shows where something to start or switch is' {
            Mock Invoke-MenuItem { }
            Open-MenuResult $ui 'olddrivers'
            Should -Invoke Invoke-MenuItem -Times 1 -Exactly
            foreach ($k in 'update', 'clear', 'schedule', 'only') { Open-MenuResult $ui $k }
            Should -Invoke Invoke-MenuItem -Times 1 -Exactly
            $ui.Page | Should -Be 'Update'
            Set-MenuPage $ui 'Home'
        }
        It 'fits a narrow window: the pages'' names under their icons, and the search above' {
            Set-MenuLayout $ui 860
            $ui.NavColumn.Width.Value | Should -Be 88
            $ui.SearchTop.Children.Contains($ui.SearchBox) | Should -BeTrue
            foreach ($w in $ui.NavWords) { "$($w.Row.Orientation) $($w.Word.Visibility)" | Should -Be 'Vertical Visible' }
            Set-MenuLayout $ui 1100
            $ui.NavColumn.Width.Value | Should -Be 248
            "$($ui.NavWords[0].Row.Orientation)" | Should -Be 'Horizontal'
            $ui.SearchPlace.Children.Contains($ui.SearchBox) | Should -BeTrue
        }
        Context 'before its other pages are made' {
            BeforeAll { $whole = New-MenuForm $RepoRoot; Initialize-MenuPage $whole; Update-MenuForm $whole }
            AfterAll { $whole.Window.Close() }
            BeforeEach { $new = New-MenuForm $RepoRoot; Update-MenuForm $new }
            AfterEach { $new.Window.Close() }
            It 'has only Home at first' {
                $new.Pages['Home'].Children.Count | Should -BeGreaterThan 0
                foreach ($p in 'Update', 'Clean up', 'Reports', 'Fix and go back', 'This tool') { $new.Pages[$p].Children.Count | Should -Be 0 }
            }
            It 'makes the page that is clicked, whole, as the others already are: <Page>' -ForEach @(
                @{ Page = 'Update' }, @{ Page = 'Clean up' }, @{ Page = 'Reports' }, @{ Page = 'Fix and go back' }, @{ Page = 'This tool' }
            ) {
                Invoke-Click $new.Nav[$Page]
                $new.Page | Should -Be $Page
                "$($new.Pages[$Page].Visibility)" | Should -Be 'Visible'
                Get-TestTexts $new.Pages[$Page] | Should -Be (Get-TestTexts $whole.Pages[$Page])
                @($new.ToMake | ForEach-Object Page) | Should -Not -Contain $Page
                $new.ToMake.Count | Should -BeGreaterThan 0
            }
            It 'shows on a page made later what is known already: a run, the switches and the steps' {
                Mock Get-UpdateTask { @{ State = 'Ready' } }
                Mock Test-RunInProgress { $true }
                Mock Get-RunProgress { [pscustomobject]@{ Step = 'WSL'; Number = 7; Total = 41; StepStarted = (Get-Date).ToString('s') } }
                Mock Invoke-MenuItem { }
                Update-MenuForm $new
                foreach ($p in 'This tool', 'Update', 'Clean up') { Set-MenuPage $new $p }
                $new.Buttons['schedule'].IsChecked | Should -BeTrue
                Should -Invoke Invoke-MenuItem -Times 0 -Exactly
                $new.RunCards[1].Text.Text | Should -BeLike 'Step 7 of 41, WSL*'
                @($new.Runners | Where-Object IsEnabled) | Should -BeNullOrEmpty
                $new.Facts['cleanup'].Text | Should -Be 'Measuring...'
                foreach ($s in $new.Steps.Keys) { $new.Steps[$s].ToolTip | Should -Not -BeNullOrEmpty }
            }
            It 'finds the steps and the entries, and shows where one is' {
                $new.Search.Text = 'winget'
                @($new.Found.Children | ForEach-Object Tag) | Should -Contain 'winget apps'
                Open-MenuResult $new 'schedule'
                $new.Page | Should -Be 'This tool'
                $new.Buttons['schedule'] | Should -Not -BeNullOrEmpty
                Open-MenuResult $new 'only'
                $new.Page | Should -Be 'Update'
            }
            It 'stays on the page shown while the others are made one by one' {
                while ($new.ToMake.Count) { New-MenuPart $new $new.ToMake[0]; Update-MenuForm $new }
                @($new.Pages.Keys | Where-Object { "$($new.Pages[$_].Visibility)" -eq 'Visible' }) | Should -Be @('Home')
                foreach ($p in $whole.Pages.Keys) { if ($p -ne 'Home') { Get-TestTexts $new.Pages[$p] | Should -Be (Get-TestTexts $whole.Pages[$p]) -Because $p } }
                @($new.Buttons.Keys) | Sort-Object | Should -Be @(Get-MenuItems $false | ForEach-Object Key | Sort-Object)
            }
        }
    }
    Context 'what the buttons do' {
        BeforeAll {
            Mock Start-Process { }
            Mock Test-IsAdmin { $false }
            Mock Start-App { }
            Mock Set-Shortcut { }
            $Run = @{ LogRoot = Join-Path $TestTemp 'menu-logs' }
            New-Item -ItemType File -Force -Path (Join-Path $Run.LogRoot 'Report\2026-12\r.html') | Out-Null
            function Get-TestMenuItem([string]$Key) { Get-MenuItems $false | Where-Object Key -eq $Key }
        }
        It '"Clean up now" asks first, then runs only the Disk cleanup step' {
            [void](Invoke-MenuItem (Get-TestMenuItem 'cleanup') $RepoRoot @() { param($Q) $script:asked = $Q; $false })
            Should -Invoke Start-App -Times 0 -Exactly
            $script:asked | Should -BeLike '*deletes for good*Your documents, pictures and apps are not touched*'
            [void](Invoke-MenuItem (Get-TestMenuItem 'cleanup') $RepoRoot @() { $true })
            Should -Invoke Start-App -Times 1 -Exactly -ParameterFilter { ($Options -join '|') -eq '-Window|Run|-Only|Disk cleanup' }
        }
        It '"Clear all runs and history" asks first, then moves the runs to the Recycle Bin' {
            Mock Test-RunInProgress { $false }
            Mock Clear-RunData { 0 }
            $logs = Join-Path $TestTemp 'clear-logs'
            foreach ($f in 'history.csv', 'Report\2026-12\r.html', 'Driver backups\x\d.inf', 'state\security.json') { New-Item -ItemType File -Force -Path (Join-Path $logs $f) | Out-Null }
            $Run = @{ LogRoot = $logs }
            Invoke-MenuItem (Get-TestMenuItem 'clear') $RepoRoot @() { $false } | Should -BeNullOrEmpty
            Should -Invoke Clear-RunData -Times 0 -Exactly
            Invoke-MenuItem (Get-TestMenuItem 'clear') $RepoRoot @() { $true } | Should -BeLike 'All runs and the history are in the Recycle Bin*'
            Should -Invoke Clear-RunData -Times 1 -Exactly -ParameterFilter { @($Items | ForEach-Object Name | Sort-Object) -join ',' -eq 'history.csv,Report' }
            Mock Test-RunInProgress { $true }
            Invoke-MenuItem (Get-TestMenuItem 'clear') $RepoRoot @() { $true } | Should -BeLike 'A run is going on*'
            $Run = @{ LogRoot = Join-Path $TestTemp 'no-such-logs' }
            Mock Test-RunInProgress { $false }
            Invoke-MenuItem (Get-TestMenuItem 'clear') $RepoRoot @() { $true } | Should -Be 'There are no runs to clear.'
        }
        It '"Run all but the ticked steps" needs a ticked step, and leaves those out' {
            Invoke-MenuItem (Get-TestMenuItem 'skip') $RepoRoot @() | Should -BeLike 'Tick the steps to leave out*'
            [void](Invoke-MenuItem (Get-TestMenuItem 'skip') $RepoRoot @('Docker cleanup', 'WSL'))
            Should -Invoke Start-App -Times 1 -Exactly -ParameterFilter { ($Options -join '|') -eq '-Window|Run|-Skip|Docker cleanup,WSL' }
        }
        It '"Stop the run" asks first, then asks the run to stop' {
            $Run = @{ LogRoot = Join-Path $TestTemp 'stop-logs'; Started = Get-Date }
            Mock Test-RunInProgress { $false }
            Invoke-MenuItem (Get-TestMenuItem 'stop') $RepoRoot @() { $true } | Should -Be 'No run is going on.'
            Mock Test-RunInProgress { $true }
            Set-RunProgress 'winget apps' 2 9
            $global:asked = $null
            Invoke-MenuItem (Get-TestMenuItem 'stop') $RepoRoot @() { param($q) $global:asked = $q; $false } | Should -BeNullOrEmpty
            $global:asked | Should -BeLike '*step 2 of 9, winget apps*'
            Test-StopRequested | Should -BeFalse
            Invoke-MenuItem (Get-TestMenuItem 'stop') $RepoRoot @() { $true } | Should -BeLike 'Stopping the run*'
            Test-StopRequested | Should -BeTrue
            Clear-RunProgress
            Remove-Variable asked -Scope Global
        }
        It '"Show the restore points" opens their window' {
            Mock Show-RestorePoints { }
            [void](Invoke-MenuItem (Get-TestMenuItem 'restore') $RepoRoot @())
            Should -Invoke Show-RestorePoints -Times 1 -Exactly
        }
        It 'runs update.ps1 with the entry''s options, in a window of its own' {
            Invoke-MenuItem (Get-TestMenuItem 'check') $RepoRoot '' | Should -BeNullOrEmpty
            Should -Invoke Start-App -Times 1 -Exactly -ParameterFilter { ($Options -join '|') -eq '-Window|Run|-Check' }
        }
        It 'passes the options the way update.ps1 reads them' {
            # Run the command the menu builds, with update.ps1 replaced by a script that echoes what it gets.
            $echo = Join-Path $TestTemp 'echo args.ps1'
            Set-Content -LiteralPath $echo -Value 'param([string[]]$Only, [switch]$List) "List=$List Only=$($Only -join ''|'')"'
            $run = { param($Options) & cmd.exe /d /c "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$echo`" $(ConvertTo-OptionText $Options)" }
            & $run @('-List') | Should -Be 'List=True Only='
            & $run @('-Only', "winget,it's") | Should -Be "List=False Only=winget,it's"
        }
        It 'shows the steps and the setup check in a window' {
            Mock Show-CommandWindow { $true }
            Invoke-MenuItem (Get-TestMenuItem 'list') $RepoRoot '' | Should -BeNullOrEmpty
            Invoke-MenuItem (Get-TestMenuItem 'doctor') $RepoRoot '' | Should -BeNullOrEmpty
            Should -Invoke Show-CommandWindow -Times 1 -Exactly -ParameterFilter { $Command -like "*update.ps1' -List" }
            Should -Invoke Show-CommandWindow -Times 1 -Exactly -ParameterFilter { $Command -like "*update.ps1' -Doctor" }
        }
        It 'turns the schedule on and off without a terminal' {
            Mock Register-UpdateTask { }
            Mock Unregister-UpdateTask { $true }
            Invoke-MenuItem (Get-TestMenuItem 'schedule') $RepoRoot '' | Should -BeNullOrEmpty
            Should -Invoke Register-UpdateTask -Times 1 -Exactly
            Invoke-MenuItem (Get-MenuItems $true | Where-Object Key -eq 'schedule') $RepoRoot '' | Should -BeNullOrEmpty
            Should -Invoke Unregister-UpdateTask -Times 1 -Exactly
        }
        It 'removes what was set up only after a yes' {
            Mock Test-RunInProgress { $false }
            Mock Get-UninstallItems { [pscustomobject]@{ Kind = 'Task'; Label = 'The scheduled runs'; Target = 'x' } }
            Mock Remove-UninstallItem { }
            $copy = Join-Path $TestTemp 'a-copy'
            Invoke-MenuItem (Get-TestMenuItem 'uninstall') $copy @() { $false } | Should -BeNullOrEmpty
            Should -Invoke Remove-UninstallItem -Times 0 -Exactly
            Invoke-MenuItem (Get-TestMenuItem 'uninstall') $copy @() { $true } | Should -BeLike "Removed. To finish, delete its folder: $copy*"
            Should -Invoke Remove-UninstallItem -Times 1 -Exactly
        }
        It '"Run only the ticked steps" needs a ticked step, and runs those steps' {
            Invoke-MenuItem (Get-TestMenuItem 'only') $RepoRoot @() | Should -BeLike 'Tick the steps*'
            Should -Invoke Start-App -Times 0 -Exactly
            [void](Invoke-MenuItem (Get-TestMenuItem 'only') $RepoRoot @('winget apps', 'Node.js'))
            Should -Invoke Start-App -Times 1 -Exactly -ParameterFilter { ($Options -join '|') -eq '-Window|Run|-Only|winget apps,Node.js' }
        }
        It 'opens the last report, or says there is none' {
            [void](Invoke-MenuItem (Get-TestMenuItem 'report') $RepoRoot '')
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*r.html' }
            $Run = @{ LogRoot = Join-Path $TestTemp 'no-logs' }
            Invoke-MenuItem (Get-TestMenuItem 'report') $RepoRoot '' | Should -BeLike 'No reports yet: *'
            Invoke-MenuItem (Get-TestMenuItem 'history') $RepoRoot '' | Should -BeLike 'No runs recorded yet: *'
        }
        It 'adds the desktop shortcut and the tray icon' {
            [void](Invoke-MenuItem (Get-TestMenuItem 'desktop') $RepoRoot '')
            [void](Invoke-MenuItem (Get-TestMenuItem 'tray') $RepoRoot '')
            Should -Invoke Set-Shortcut -Times 1 -Exactly -ParameterFilter { $Which -eq 'Desktop' -and -not $Remove }
            Should -Invoke Set-Shortcut -Times 1 -Exactly -ParameterFilter { $Which -eq 'Tray' -and -not $Remove }
            Should -Invoke Start-Process -Times 0 -Exactly
        }
    }
    It 'adds names to a list setting in settings.local.psd1, keeping the rest' {
        $root = Join-Path $TestTemp 'add-items'
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        Copy-Item (Join-Path $RepoRoot 'settings.psd1') $root
        Set-Content (Join-Path $root 'settings.local.psd1') "@{ UnusedAppDays = 30; KeepPackages = @('rich') }"
        Add-LocalSettingItems $root 'KeepPackages' @('typescript', 'rich') | Should -Be @('rich', 'typescript')
        $s = Read-Settings (Join-Path $root 'settings.psd1') (Join-Path $root 'settings.local.psd1')
        $s.KeepPackages | Should -Be @('rich', 'typescript')
        $s.UnusedAppDays | Should -Be 30
    }
    Context 'the windows for unused apps, going back, and comparing runs' {
        It 'lists the unused apps, and drops the ones uninstalled or left out' {
            $key = 'HKCU:\Software\update-windows-test-app'
            New-Item -Path $key -Force | Out-Null
            $state = @{ Run = '2026-12-04 03:00'; Days = 90; Since = '2025-01-14'
                        Apps = @([pscustomobject]@{ Name = 'Big Game'; Bytes = 10GB; LastUsed = $null; Uninstall = 'steam://uninstall/1'; Key = $key }
                                 [pscustomobject]@{ Name = 'Gone App'; Bytes = 1GB; LastUsed = '2025-06-01'; Uninstall = 'x.exe'; Key = 'HKCU:\Software\update-windows-no-such-key' }) }
            $still = Select-StillInstalledApps $state
            @($still.Apps | ForEach-Object Name) | Should -Be @('Big Game')
            $ui = New-UnusedAppsForm $state
            $ui.List.Items.Count | Should -Be 2
            $ui.List.Items[0].Cells | Should -Be @('Big Game', (Format-Size 10GB), 'not since the records began')
            $ui.List.Items[1].Cells[2] | Should -Be '1 June 2025'
            $ui.Summary.Text | Should -BeLike "2 apps not opened in 90 days or more, $(Format-Size 11GB) in all. Found by the run on 4 December*"
            $ui.Note.Text | Should -BeLike '*its records go back to 14 January 2025*'
            @((Remove-AppsFromUnusedState $state @('Big Game')).Apps | ForEach-Object Name) | Should -Be @('Gone App')
            Set-UnusedAppsView $ui (Remove-AppsFromUnusedState $state @('Big Game', 'Gone App'))
            $ui.Empty.Text | Should -BeLike 'No unused apps, as of the run on 4 December*'
            "$($ui.Empty.Visibility)" | Should -Be 'Visible'
            $ui.Window.Close()
            Remove-Item -Path $key -Force
        }
        It 'shows what a run changed, the ones that can go back first' {
            $logs = Join-Path $TestTemp 'undo-logs'
            $dir = Join-Path $logs 'App lists\2026-12\2026-12-04_030000'
            New-Item -ItemType Directory -Force -Path "$dir\before", "$dir\after" | Out-Null
            Set-Content "$dir\before\npm-global.json" '{"dependencies":{"typescript":{"version":"5.3.0"}}}'
            Set-Content "$dir\after\npm-global.json" '{"dependencies":{"typescript":{"version":"5.4.0"}}}'
            Set-Content "$dir\before\installed-programs.csv" "`"DisplayName`",`"DisplayVersion`"`n`"App`",`"1`""
            Set-Content "$dir\after\installed-programs.csv" "`"DisplayName`",`"DisplayVersion`"`n`"App`",`"2`""
            $runs = @(Get-AppListRuns $logs)
            $ui = New-UndoForm $runs
            Set-UndoView $ui $runs[0]
            $ui.List.Items[0].Cells | Should -Be @('typescript', 'npm', '5.3.0', '5.4.0', 'Yes')
            $ui.List.Items[1].Cells[4] | Should -Be 'No older version available'
            $ui.Summary.Text | Should -BeLike '2 changes in the run on 2026-12-04 03:00; 1 can go back*'
            $ui.GoButton.IsEnabled | Should -BeFalse
            Select-UndoApp $ui 'typescript'
            $ui.GoButton.IsEnabled | Should -BeTrue
            $ui.Count.Text | Should -Be 'typescript, back to 5.3.0'
            Select-UndoApp $ui 'App'
            $ui.GoButton.IsEnabled | Should -BeFalse
            $ui.Window.Close()
        }
        It 'offers the runs to compare, the last two picked' {
            $ui = New-CompareForm @('2026-12-04 03:00', '2026-12-03 03:00', '2026-12-01 03:00')
            $ui.First.SelectedItem | Should -Be '2026-12-03 03:00'
            $ui.Second.SelectedItem | Should -Be '2026-12-04 03:00'
            $ui.CompareButton.IsDefault | Should -BeTrue
            $ui.CloseButton.IsCancel | Should -BeTrue
            $ui.Window.Close()
        }
        It 'says when there is nothing to show yet' {
            $Run = @{ LogRoot = Join-Path $TestTemp 'empty-logs' }
            Show-UnusedApps $RepoRoot | Should -BeLike 'No list yet*'
            Show-UndoWindow $RepoRoot | Should -BeLike 'No run has saved*'
            Mock Get-RunHistory { [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'x' } }
            Show-CompareRuns | Should -Be 'There need to be two runs to compare.'
        }
    }
    It 'lists the restore points, newest first' {
        Mock Get-ComputerRestorePoint {
            [pscustomobject]@{ CreationTime = '20261201030000.000000-000'; Description = 'Before updates'; RestorePointType = 12 }
            [pscustomobject]@{ CreationTime = '20261203030000.000000-000'; Description = 'Installed X'; RestorePointType = 0 }
        }
        $p = @(Get-RestorePoints)
        $p.Count | Should -Be 2
        $p[0].Description | Should -Be 'Installed X'
        $p[0].Type | Should -Be 'App installed'
        $p[1].Type | Should -Be 'Settings changed'
        $ui = New-RestorePointsForm $p '1.2 GB of at most 5 GB'
        $ui.List.Items.Count | Should -Be 2
        $ui.List.Items[0].Cells[2] | Should -Be 'Installed X'
        $ui.Summary.Text | Should -BeLike '2 restore points; the newest is from * December 2026, *'
        $ui.Note.Text | Should -BeLike '*They use 1.2 GB of at most 5 GB on*'
        Set-UiSort $ui 0
        $ui.List.Items[0].Cells[2] | Should -Be 'Before updates'
        $ui.Window.Close()
        $none = New-RestorePointsForm @() $null
        $none.Empty.Text | Should -BeLike 'No restore points*'
        "$($none.Empty.Visibility)" | Should -Be 'Visible'
        $none.Note.Text | Should -Not -BeLike '*They use*'
        $none.CreateButton.Content | Should -Be 'Create one now'
        Set-RestorePointsView $none $p $null
        $none.List.Items.Count | Should -Be 2
        $none.Summary.Text | Should -BeLike '2 restore points*'
        $none.Window.Close()
    }
    It 'makes a restore point now, and says when Windows declines' {
        Mock Enable-ComputerRestore { }
        Mock Checkpoint-Computer { }
        New-RestorePointNow | Should -Be 'Made a restore point.'
        Mock Checkpoint-Computer { Write-Warning 'A new system restore point cannot be created because one has already been created within the past 1440 minutes.' }
        New-RestorePointNow | Should -BeLike 'Windows makes at most one restore point a day*'
        Mock Checkpoint-Computer { throw 'access denied' }
        New-RestorePointNow | Should -BeLike "Couldn't make a restore point: access denied"
    }
    It 'shows what each step did last when you point at it' {
        $rows = @(
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'winget apps'; Status = 'OK'; Minutes = '4'; Note = '3 updated' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'winget apps'; Status = 'FAILED (exit code 1)'; Minutes = '2'; Note = '' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'WSL'; Status = 'OK'; Minutes = '1'; Note = 'up to date' }
        )
        $tips = Get-StepTips $rows
        $tips['winget apps'] | Should -Be "Last run 2026-12-02 03:00: FAILED (exit code 1)`n1 of 2 runs OK; usually 4 min."
        $tips['WSL'] | Should -Be "Last run 2026-12-02 03:00: OK - up to date`n1 of 1 runs OK; usually 1 min."
    }
    It 'says in words when the runs are scheduled' {
        Get-ScheduleText $false $null 'Not scheduled.' | Should -BeLike 'Off: *'
        $at = (Get-Date).Date.AddDays(1).AddHours(3)
        Get-ScheduleText $true $at 'Scheduled: Ready, last run 2026-12-27 03:00 (result 0)' | Should -Be 'Runs by itself. Next: tomorrow at 03:00. The days and time are in the settings, under Schedule.'
        Get-ScheduleText $true $at 'Scheduled: Ready, last run 2026-12-27 03:00 (result 1)' | Should -BeLike '*ended with an error (code 1)*'
        Get-ScheduleText $true $null 'Scheduled: Disabled' | Should -BeLike 'Switched off in Windows* Task Scheduler*'
    }
    It "reads what to do from the last run in a step's newest log" {
        $logs = Join-Path $TestTemp 'advice-logs'
        New-Item -ItemType Directory -Force (Join-Path $logs 'Backups\2026-12') | Out-Null
        Set-Content (Join-Path $logs 'Backups\2026-12\2026-12-01.log') 'WARNING: an older day'
        Set-Content (Join-Path $logs 'Backups\2026-12\2026-12-02.log') '===== Run started 1 =====', 'WARNING: an older run', '===== Run started 2 =====', 'x', 'WARNING: Turn it on.', 'WARNING: And that.'
        Get-StepAdvice $logs 'Backups' | Should -Be 'Turn it on. (And 1 more, in its log.)'
        Add-Content (Join-Path $logs 'Backups\2026-12\2026-12-02.log') '===== Run started 3 =====', "WARNING: $('word ' * 100)"
        (Get-StepAdvice $logs 'Backups').Length | Should -BeLessThan 230
        Get-StepAdvice $logs 'No such step' | Should -Be ''
    }
    It 'shows how much space the driver backups take' {
        $logs = Join-Path $TestTemp 'driver-state'
        Get-DriverBackupsText $logs | Should -BeNullOrEmpty
        Save-DriverBackupsState $logs @([pscustomobject]@{ Name = '2026-12-02_030000'; Bytes = 3GB }, [pscustomobject]@{ Name = '2026-11-01_030000'; Bytes = 2GB })
        Get-DriverBackupsText $logs | Should -Be 'Driver backups: 2, 5.0 GB (the newest from 2026-12-02).'
    }
    It 'reads the space restore points use from vssadmin' {
        $out = @('Shadow Copy Storage association', '   Used Shadow Copy Storage space: 1.23 GB (0%)',
                 '   Allocated Shadow Copy Storage space: 1.5 GB (0%)', '   Maximum Shadow Copy Storage space: 5 GB (1%)')
        Get-RestorePointSpace $out | Should -Be '1.23 GB of at most 5 GB'
        Get-RestorePointSpace @('Error: You do not have the correct permissions') | Should -BeNullOrEmpty
    }
    It 'says when in words: <Text>' -ForEach @(
        @{ When = '2026-12-29 17:27'; Text = 'today at 17:27' }
        @{ When = '2026-12-28 03:00'; Text = 'yesterday at 03:00' }
        @{ When = '2027-01-03 03:00'; Text = 'on Sunday at 03:00' }
        @{ When = '2026-12-01 03:00'; Text = 'on 1 December at 03:00' }
        @{ When = '2025-12-01 03:00'; Text = 'on 1 December 2025 at 03:00' }
    ) { Format-When ([datetime]$When) ([datetime]'2026-12-29 18:00') | Should -Be $Text }
    It 'says on the cards what the last run found' {
        $logs = Join-Path $TestTemp 'fact-logs'
        $LogRoot = $logs
        New-Item -ItemType File -Force -Path (Join-Path $logs 'Cleanup records\2025-11\2025-11-04_030000.txt') | Out-Null
        New-Item -ItemType Directory -Force -Path (Join-Path $logs 'state') | Out-Null
        ConvertTo-Json -Depth 5 @{ Run = 'x'; Days = 90; Since = 'x'; Apps = @(@{ Name = 'Big Game'; Bytes = 10GB }) } | Set-Content (Join-Path $logs 'state\unused-apps.json')
        ConvertTo-Json -Depth 5 @{ Run = 'x'; Groups = @(@{ Bytes = 1GB; Count = 3; Wasted = 2GB; Paths = @('a', 'b', 'c') }) } | Set-Content (Join-Path $logs 'state\duplicate-files.json')
        $f = Get-MenuFacts $logs
        $f.unused | Should -Be "1 app, $(Format-Size 10GB)"
        $f.duplicates | Should -Be "2 extra copies, $(Format-Size 2GB)"
        $f.cleanups | Should -Be '4 November 2025'
        (Get-MenuFacts (Join-Path $TestTemp 'none')).Contains('unused') | Should -BeFalse
    }
    It 'finds the newest report' {
        $logs = Join-Path $TestTemp 'menu-logs2'
        $old = New-Item -ItemType File -Force -Path (Join-Path $logs 'Report\2026-11\old.html')
        $old.LastWriteTime = (Get-Date).AddDays(-5)
        New-Item -ItemType File -Force -Path (Join-Path $logs 'Report\2026-12\new.html') | Out-Null
        Split-Path (Get-LastReportPath $logs) -Leaf | Should -Be 'new.html'
        Get-LastReportPath (Join-Path $TestTemp 'nothing') | Should -BeNullOrEmpty
    }
}

Describe 'More menu windows' {
    BeforeAll {
        # A click on a check box, as the mouse does it: the tick changes, then the click is told.
        function Invoke-Tick($Box, [bool]$On) { $Box.IsChecked = $On; $Box.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    }
    It 'shows what starts with Windows, ticked when on, and finds what was switched' {
        $apps = @(
            [pscustomobject]@{ Name = 'Steam'; Where = 'Run (you)'; Command = 'steam.exe'; Enabled = $true }
            [pscustomobject]@{ Name = 'OneDrive'; Where = 'Run (you)'; Command = 'onedrive.exe'; Enabled = $false }
        )
        $ui = New-StartupAppsForm $apps
        $ui.Summary.Text | Should -BeLike '1 of the 2 listed here start with Windows*'
        @($ui.List.Items | ForEach-Object Ticked) | Should -Be @($true, $false)
        Get-StartupChanges $ui.Rows | Should -BeNullOrEmpty
        $ui.ApplyButton.IsEnabled | Should -BeFalse
        $ui.List.Items[0].Cells[1] | Should -Be 'Only you'
        Format-StartupWhere 'Run (all users, 32-bit)' | Should -Be 'Everyone'
        Format-StartupWhere 'Startup folder (you)' | Should -Be 'Only you (Startup folder)'
        Format-StartupWhere 'Scheduled task' | Should -Be 'Scheduled task'
        $ui.List.Items[0].Ticked = $false
        Update-UiCount $ui
        $ui.ApplyButton.IsEnabled | Should -BeTrue
        $ui.Count.Text | Should -Be '1 change to apply'
        $c = @(Get-StartupChanges $ui.Rows)
        $c | Should -HaveCount 1
        $c[0].App.Name | Should -Be 'Steam'
        $c[0].Enabled | Should -BeFalse
        $ui.Window.Close()
    }
    It "offers a run's lists to install from, all ticked, and only runs the ticked ones" {
        $logs = Join-Path $TestTemp 'reinstall-logs'
        $dir = Join-Path $logs 'App lists\2026-12\2026-12-04_030000\after'
        New-Item -ItemType Directory -Force $dir | Out-Null
        Set-Content "$dir\npm-global.json" '{"dependencies":{"typescript":{"version":"5.3.0"}}}'
        Set-Content "$dir\pip-3.12.txt" 'requests==2.31.0'
        $runs = @(Get-AppListRuns $logs)
        $ui = New-ReinstallForm $runs
        Set-ReinstallView $ui $runs[0]
        @($ui.Sources.Children | ForEach-Object Content) | Should -Be @('Node.js tools (npm): 1', 'Python 3.12 packages (pip): 1')
        Get-ReinstallScript $ui | Should -Be "# npm`r`nnpm install -g typescript`r`n# pip (Python 3.12)`r`npy -3.12 -m pip install requests"
        Invoke-Tick $ui.Sources.Children[0] $false
        Get-ReinstallScript $ui | Should -Be "# pip (Python 3.12)`r`npy -3.12 -m pip install requests"
        $ui.Text.Text | Should -Be (Get-ReinstallScript $ui)
        $ui.Count.Text | Should -Be '1 of 2 lists ticked'
        Invoke-Tick $ui.Sources.Children[1] $false
        $ui.InstallButton.IsEnabled | Should -BeFalse
        $ui.SameBox.IsChecked = $true
        Set-ReinstallView $ui $runs[0]
        $ui.InstallButton.IsEnabled | Should -BeTrue
        $ui.Text.Text | Should -BeLike '*npm install -g typescript@5.3.0*'
        $ui.Window.Close()
    }
    It "shows a step's log by day, filtered" {
        $root = Join-Path $TestTemp 'viewer-logs'
        New-Item -ItemType Directory -Force "$root\npm\2026-12" | Out-Null
        Set-Content "$root\npm\2026-12\2026-12-04.log" "one`nWARNING: two`nthree"
        Set-Content "$root\npm\2026-12\2026-12-03.log" 'older'
        $ui = New-LogForm @(Get-StepLogs $root)
        $ui.Steps.SelectedIndex = 0
        Set-LogFiles $ui
        @($ui.Files.Items) | Should -Be @('2026-12-04', '2026-12-03')
        Set-LogText $ui
        $ui.Count.Text | Should -Be '3 lines'
        $ui.Filter.Text = 'warning'
        Set-LogText $ui
        $ui.Text.Text | Should -Be 'WARNING: two'
        $ui.Count.Text | Should -Be '1 of 3 lines'
        $ui.Filter.Text = 'nowhere'
        Set-LogText $ui
        $ui.Count.Text | Should -Be 'None of the 3 lines has that'
        $ui.Window.Close()
    }
    It 'opens the logs at the step asked for, with its newest day, and follows what is picked' {
        $root = Join-Path $TestTemp 'viewer-logs-2'
        foreach ($x in @(@('npm', '2026-12-04', 'npm new'), @('npm', '2026-12-03', 'npm old'), @('winget apps', '2026-12-04', "winget one`nwinget two"))) {
            New-Item -ItemType Directory -Force "$root\$($x[0])\2026-12" | Out-Null
            Set-Content "$root\$($x[0])\2026-12\$($x[1]).log" $x[2]
        }
        $Run = @{ LogRoot = $root }
        Mock Write-WindowError { }
        Mock Show-UiWindow {
            $script:seen = @($Ui.Steps.SelectedItem, $Ui.Text.Text)
            $Ui.Filter.Text = 'TWO'; $script:seen += $Ui.Text.Text; $Ui.Filter.Text = ''
            $Ui.Steps.SelectedItem = 'npm'; $script:seen += $Ui.Text.Text
            $Ui.Files.SelectedItem = '2026-12-03'; $script:seen += $Ui.Text.Text
            $Ui.Window.Close()
        }
        Show-LogWindow 'winget apps' | Should -BeNullOrEmpty
        $script:seen | Should -Be @('winget apps', "winget one`r`nwinget two", 'winget two', 'npm new', 'npm old')
        # What can be run again is found out after the window is drawn.
        Mock Get-StepNames { 'npm', 'Disk cleanup' }
        Mock Show-UiWindow {
            $script:seen = @("$($Ui.AgainButton.Visibility)")
            Invoke-UiFill $Ui; $script:seen += "$($Ui.AgainButton.Visibility)"
            $Ui.Steps.SelectedItem = 'winget apps'; $script:seen += "$($Ui.AgainButton.Visibility)"
            $Ui.Window.Close()
        }
        Show-LogWindow 'npm' | Should -BeNullOrEmpty
        $script:seen | Should -Be @('Collapsed', 'Visible', 'Collapsed')
        Mock Show-UiWindow { $script:seen = @($Ui.Steps.SelectedItem); $Ui.Window.Close() }
        # Without a step: the first one. A step without a log: a message, not another step's log.
        Show-LogWindow | Should -BeNullOrEmpty
        $script:seen[0] | Should -Be 'npm'
        Show-LogWindow 'Backups' | Should -BeLike 'There is no log for Backups any more.*'
        Should -Invoke Show-UiWindow -Times 3 -Exactly
        Should -Invoke Write-WindowError -Times 0 -Exactly
    }
    It 'opens the list of reports before it has looked for them' {
        $root = Join-Path $TestTemp 'reports-later'
        New-Item -ItemType Directory -Force "$root\Report\2026-12" | Out-Null
        Set-Content "$root\Report\2026-12\2026-12-04_030000.html" 'x'
        $Run = @{ LogRoot = $root }; $LogRoot = $root
        Mock Show-UiWindow { $script:seen = @($Ui.Rows.Count, $Ui.Empty.Text); Invoke-UiFill $Ui; $script:seen += $Ui.Rows[0].Cells[0]; $Ui.Window.Close() }
        Show-AllReports | Should -BeNullOrEmpty
        $script:seen | Should -Be @(0, 'Looking for the reports...', '4 December 2026, 03:00')
        Remove-Item "$root\Report" -Recurse
        Mock Show-UiWindow { Invoke-UiFill $Ui; $script:seen = @($Ui.Empty.Text); $Ui.Window.Close() }
        Show-AllReports | Should -BeNullOrEmpty
        $script:seen | Should -Be @('No reports yet. The next run writes the first one.')
    }
    It 'lists the old driver versions, none ticked' {
        $d = @([pscustomobject]@{ Published = 'oem1.inf'; Name = 'amd.inf'; Version = '31.0'; Date = (Get-Date '2025-01-01'); Class = 'Display'; Provider = 'AMD'; Bytes = 2GB })
        $ui = New-OldDriversForm $d
        $ui.List.Items[0].Ticked | Should -BeFalse
        $ui.List.Items[0].Cells[2] | Should -Be '1 January 2025'
        $ui.List.Items[0].Cells[3] | Should -Be 'Graphics'
        $ui.Summary.Text | Should -BeLike "1 old version of drivers*$(Format-Size 2GB)*"
        $ui.Count.Text | Should -Be '0 drivers ticked'
        Set-OldDriversView $ui @()
        $ui.Empty.Text | Should -BeLike 'No old driver versions*'
        "$($ui.Empty.Visibility)" | Should -Be 'Visible'
        $ui.RemoveButton.IsEnabled | Should -BeFalse
        $ui.Window.Close()
    }
    It 'says when there is nothing to show yet' {
        $Run = @{ LogRoot = Join-Path $TestTemp 'empty-logs-2' }
        Show-ReinstallWindow | Should -BeLike 'No run has saved*'
        Show-LogWindow | Should -BeLike 'No logs yet.*'
    }
}

Describe 'The menu after its steps changed' {
    It 'lists a step that was switched on, keeps the ticks, and says what is wrong with a file' {
        $root = Join-Path $TestTemp 'menu-steps'
        New-Item -ItemType Directory -Force "$root\steps", "$root\my-steps" | Out-Null
        Copy-Item "$RepoRoot\settings.psd1" $root
        Set-Content "$root\steps\100-one.ps1" "@{ Name = 'One'; Run = { } }`n@{ Name = 'Two'; Run = { } }"
        $was = $Run.Settings
        try {
            Update-RunSettings $root
            $ui = New-MenuForm $root
            Initialize-MenuPage $ui
            @($ui.Steps.Keys) | Should -Be @('One', 'Two')
            $parts = $ui.Pages['Update'].Children.Count
            Update-MenuSteps $ui | Should -BeFalse
            $ui.Steps['Two'].IsChecked = $true
            Set-Content "$root\settings.local.psd1" "@{ ExtraSteps = @('Bun') }"
            Set-Content "$root\my-steps\120-mine.ps1" "@{ Name = 'Mine'; Help = 'My own thing'; Run = { } }"
            Update-MenuSteps $ui | Should -BeTrue
            @($ui.Steps.Keys) | Should -Be @('One', 'Two', 'Mine', 'Bun')
            Get-MenuTicks $ui | Should -Be 'Two'
            $ui.Pages['Update'].Children.Count | Should -Be $parts
            [Windows.Automation.AutomationProperties]::GetHelpText($ui.Steps['Mine']) | Should -Be 'My own thing'
            [Windows.Automation.AutomationProperties]::GetHelpText($ui.Steps['Bun']) | Should -Be 'The Bun JavaScript runtime'
            Set-Content "$root\my-steps\130-bad.ps1" '@{ Name = '
            Update-MenuSteps $ui | Should -BeTrue
            @($ui.StepParts | Where-Object { $_ -is [Windows.Controls.TextBlock] } | ForEach-Object Text) -match "^my-steps\\130-bad\.ps1 couldn't be loaded" | Should -Not -BeNullOrEmpty
            $ui.Window.Close()
            # Changed before the page is made: it gets the steps of now.
            $ui = New-MenuForm $root
            Set-Content "$root\settings.local.psd1" "@{ ExtraSteps = @() }"
            Update-MenuSteps $ui | Should -BeTrue
            Update-MenuSteps $ui | Should -BeFalse
            Set-MenuPage $ui 'Update'
            @($ui.Steps.Keys) | Should -Be @('One', 'Two', 'Mine')
            $ui.Window.Close()
        } finally { $Run.Settings = $was; $Run.StepProblems = @() }
    }
}

Describe 'Extra steps window' {
    BeforeAll {
        $tools = @(@{ Name = 'Scoop apps'; Help = 'Programs' }, @{ Name = 'Bun'; Help = 'Bun'; Note = 'Mind' }, @{ Name = 'Deno'; Help = 'Deno' }, @{ Name = 'Conda'; Help = 'Conda' })
    }
    It 'lists what is found or switched on, and counts changes' {
        $ui = New-ExtraStepsForm
        $ui.Empty.Text | Should -BeLike 'Looking at*'
        Set-ExtraStepsView $ui $tools @('Scoop apps', 'Bun') @('Deno')
        @($ui.Rows | ForEach-Object { "$($_.Data.Name) $($_.Ticked)" }) | Should -Be @('Scoop apps False', 'Bun False', 'Deno True')
        $ui.Rows[2].Cells[1] | Should -BeLike '*not found on this PC now*'
        $ui.ApplyButton.IsEnabled | Should -BeFalse
        $ui.Rows[0].Ticked = $true
        Update-UiCount $ui
        $ui.ApplyButton.IsEnabled | Should -BeTrue
        $ui.Count.Text | Should -Be '1 change to apply'
        Set-ExtraStepsView $ui $tools @() @()
        $ui.Empty.Text | Should -BeLike 'Nothing more*'
        $ui.Summary.Text | Should -Be ''
        $ui.Window.Close()
    }
    It 'saves what is switched on, and keeps names it does not list' {
        $root = Join-Path $TestTemp 'extra'
        New-Item -ItemType Directory -Force "$root\steps" | Out-Null
        Copy-Item "$RepoRoot\settings.psd1" $root
        Set-Content "$root\settings.local.psd1" "@{ ExtraSteps = @('Bun', 'Typed by hand'); MinFreeSpaceGB = 33 }"
        $was = $Run.Settings
        $Run.Settings = Read-Settings "$root\settings.psd1" "$root\settings.local.psd1"
        Mock Invoke-UiJob { 'Bun', 'Deno' }
        Mock Show-MenuMessage { }
        Mock Show-UiWindow {
            Invoke-UiFill $Ui
            ($Ui.Rows | Where-Object { $_.Data.Name -eq 'Bun' }).Ticked = $false
            ($Ui.Rows | Where-Object { $_.Data.Name -eq 'Deno' }).Ticked = $true
            Update-UiCount $Ui
            $Ui.ApplyButton.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
        try {
            Show-ExtraSteps $root | Should -BeNullOrEmpty
            $saved = Import-PowerShellDataFile "$root\settings.local.psd1"
            $saved.ExtraSteps | Should -Be @('Typed by hand', 'Deno')
            $saved.MinFreeSpaceGB | Should -Be 33
        } finally { $Run.Settings = $was }
    }
}

Describe 'Programs to update yourself window' {
    It 'lists them, and opens only a real page' {
        Mock Open-AsUser { }
        $ui = New-UnmanagedForm
        $ui.SiteButton.IsEnabled | Should -BeFalse
        Set-UnmanagedView $ui @([pscustomobject]@{ Name = 'A'; Version = '1'; Publisher = 'P'; Site = 'https://www.example.com/x' }, [pscustomobject]@{ Name = 'B'; Version = ''; Publisher = ''; Site = '' })
        $ui.Summary.Text | Should -BeLike "Runs can't update these 2 programs*"
        $ui.Rows[0].Cells[3] | Should -Be 'example.com'
        $ui.List.SelectedItem = $ui.Rows[1]; $ui.SiteButton.IsEnabled | Should -BeFalse
        $ui.List.SelectedItem = $ui.Rows[0]; $ui.SiteButton.IsEnabled | Should -BeTrue
        Open-ProgramSite $ui.Rows[0]; Open-ProgramSite $ui.Rows[1]; Open-ProgramSite $null
        Should -Invoke Open-AsUser -Times 1 -Exactly -ParameterFilter { $Path -eq 'https://www.example.com/x' }
        Set-UnmanagedView $ui @()
        $ui.Empty.Text | Should -BeLike 'Nothing here*'
        $ui.Window.Close()
    }
}

Describe 'Biggest files window' {
    It 'offers the drives and lists the files found' {
        $ui = New-BiggestFilesForm @('C:', 'D:')
        $ui.DriveBox.SelectedItem | Should -Be 'C:'
        Set-BiggestFilesView $ui @([pscustomobject]@{ Path = 'C:\big.iso'; Bytes = 4GB; Modified = (Get-Date '2026-01-02') }) 'C:'
        $ui.List.Items[0].Cells | Should -Be @('big.iso', 'C:\', (Format-Size 4GB), '2 January 2026')
        $ui.List.Items[0].Data | Should -Be 'C:\big.iso'
        $ui.Summary.Text | Should -BeLike 'The 1 biggest files on C:*'
        $ui.OpenButton.IsEnabled | Should -BeFalse
        $ui.List.SelectedItem = $ui.Rows[0]
        $ui.OpenButton.IsEnabled | Should -BeTrue
        Set-BiggestFilesView $ui @() 'D:'
        $ui.Empty.Text | Should -Be 'No files of 50 MB or more on D:.'
        $ui.OpenButton.IsEnabled | Should -BeFalse
        $ui.Window.Close()
    }
    It 'looks at the drive picked, and opens the folder of the file picked, also after sorting' {
        Mock Get-CimInstance { [pscustomobject]@{ DeviceID = 'X:'; Size = 1 }, [pscustomobject]@{ DeviceID = 'Y:'; Size = 1 } }
        Mock Invoke-UiJob { & $Command @Parameters }
        Mock Get-BiggestFiles { [pscustomobject]@{ Path = "${Root}a\small.bin"; Bytes = 1GB; Modified = $null }, [pscustomobject]@{ Path = "${Root}b\big.bin"; Bytes = 20GB; Modified = $null } }
        Mock Show-FileInExplorer { }
        Mock Write-WindowError { }
        Mock Show-UiWindow {
            $click = New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)
            $Ui.DriveBox.SelectedItem = 'Y:'; $Ui.SkipBox.IsChecked = $true
            $Ui.ScanButton.RaiseEvent($click)
            $Ui.List.SelectedItem = $Ui.List.Items[0]; $Ui.OpenButton.RaiseEvent($click)
            Set-UiSort $Ui 2
            $Ui.List.SelectedItem = $Ui.List.Items[0]; $Ui.OpenButton.RaiseEvent($click)
            $Ui.Window.Close()
        }
        $script:opened = @()
        Mock Show-FileInExplorer { $script:opened += $Path }
        Show-BiggestFiles | Should -BeNullOrEmpty
        Should -Invoke Get-BiggestFiles -Times 1 -Exactly -ParameterFilter { $Root -eq 'Y:\' -and $SkipApps }
        $script:opened | Should -Be @('Y:\b\big.bin', 'Y:\a\small.bin')
        Should -Invoke Write-WindowError -Times 0 -Exactly
    }
}

Describe 'Duplicates window and the tray windows' {
    It 'lists each copy under its file, none ticked' {
        $state = [pscustomobject]@{ Run = '2026-12-04T12:45:00'; Groups = @([pscustomobject]@{ Bytes = 1GB; Count = 2; Wasted = 1GB; Paths = @('D:\a\x.mov', 'D:\b\x.mov') }) }
        $ui = New-DuplicatesForm $state
        @($ui.List.Items.Groups | ForEach-Object { "$($_.Name)" }) | Should -Be @("2 copies of x.mov, $(Format-Size 1GB) each")
        $ui.List.Items.Count | Should -Be 2
        @(Get-UiTicked $ui).Count | Should -Be 0
        $ui.Summary.Text | Should -BeLike "1 file stored more than once, $(Format-Size 1GB) in extra copies. Found by the run on 4 December*12:45.*"
        $ui.Window.Close()
    }
    It 'keeps different files with the same name and size under headings of their own' {
        $group = { param($a, $b) [pscustomobject]@{ Bytes = 1GB; Count = 2; Wasted = 1GB; Paths = @($a, $b) } }
        $ui = New-DuplicatesForm ([pscustomobject]@{ Run = '2026-12-04T12:45:00'; Groups = @((& $group 'D:\1\x.mov' 'E:\1\x.mov'), (& $group 'D:\2\x.mov' 'E:\2\X.MOV')) })
        @($ui.List.Items.Groups | ForEach-Object ItemCount) | Should -Be @(2, 2)
        $ui.Window.Close()
    }
    It 'says when there was no search yet' {
        $LogRoot = Join-Path $TestTemp 'no-dupes'
        Show-DuplicateFiles | Should -BeLike 'No search for duplicate files yet*'
    }
    It 'offers only windows the menu has' {
        $actions = @(Get-MenuItems $false | ForEach-Object Action)
        foreach ($w in Get-TrayWindows) { $actions | Should -Contain $w.Action }
    }
}

# The windows that remove or change something, clicked through with the real action replaced: what's
# ticked is what goes, wherever sorting put its row, and again after the list was filled anew.
Describe 'Acting on what is ticked' {
    BeforeAll {
        function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
        # Ticks the rows shown at these places in the table (0: the top one).
        function Set-ShownTicks($Ui, [int[]]$At) {
            foreach ($r in $Ui.Rows) { $r.Ticked = $false }
            foreach ($i in $At) { $Ui.List.Items[$i].Ticked = $true }
            Update-UiCount $Ui
        }
        function Get-Shown($Ui) { @($Ui.List.Items | ForEach-Object { $_.Cells[0] }) -join ',' }
    }
    BeforeEach {
        $script:did = @(); $script:asked = @(); $script:shown = @(); $script:answer = 'Yes'
        # What can't be simply undone asks as a warning, so Enter gives the safe answer.
        Mock Show-Message { if ("$($Parts[3])" -like 'YesNo*') { if ("$($Parts[1])" -match '^(Uninstall|Remove|Send|Put) ') { "$($Parts[4])" | Should -Be 'Warning' }; $script:asked += $Parts[1]; $script:answer } else { $script:did += "says: $($Parts[1])"; 'OK' } }
        Mock New-SafetyRestorePoint { $script:did += "restore point: $What"; 'made' }
        Mock Start-Process { throw 'nothing may start here' }
        Mock Write-WindowError { }
    }
    AfterEach { Should -Invoke Write-WindowError -Times 0 -Exactly }

    Context 'unused apps' {
        BeforeEach {
            $root = Join-Path $TestTemp "unused-$(Get-Random)"
            $Run = @{ LogRoot = $root }
            New-Item -ItemType Directory -Force $root | Out-Null
            $apps = @(foreach ($a in @(@('Zebra', 9), @('Apple', 5), @('Mango', 7), @('Berry', 1))) {
                $key = Join-Path $root "$($a[0]).key"   # stands for the app's registry key: gone once uninstalled
                Set-Content $key 'x'
                [pscustomobject]@{ Name = $a[0]; Bytes = $a[1] * 1GB; LastUsed = '2026-01-01'; Uninstall = "$($a[0]).exe /remove"; Key = $key }
            })
            Save-UnusedAppsState $root @{ Run = '2026-12-04 03:00'; Days = 90; Since = '2025-01-14'; Apps = $apps }
            Mock Get-CurrentUninstall { @{ Text = "$($App.Uninstall)"; User = $script:forUser } }
            $script:forUser = $false
            Mock Start-Uninstall { $script:did += "uninstall: $($Command.File) $($Command.Arguments)"; Remove-Item (Join-Path $Run.LogRoot ($Command.File -replace 'exe$', 'key')) }
        }
        It 'uninstalls the ticked ones, each after its question, and a restore point first' {
            Mock Show-UiWindow {
                $script:shown += Get-Shown $Ui
                Set-UiSort $Ui 0
                $script:shown += Get-Shown $Ui
                Set-ShownTicks $Ui 0, 2           # Apple and Mango
                Invoke-Click $Ui.UninstallButton
                $script:shown += Get-Shown $Ui
                $script:shown += @(Get-UiTicked $Ui).Count
                Set-UiSort $Ui 1                  # the smallest first
                Set-ShownTicks $Ui 1              # Zebra
                Invoke-Click $Ui.UninstallButton
                $script:shown += Get-Shown $Ui
                $Ui.Window.Close()
            }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:shown | Should -Be @('Zebra,Mango,Apple,Berry', 'Apple,Berry,Mango,Zebra', 'Berry,Zebra', 0, 'Berry')
            $script:asked | Should -Be @('Apple', 'Mango', 'Zebra' | ForEach-Object { "Uninstall $_ ($(Format-Size (@{ Apple = 5GB; Mango = 7GB; Zebra = 9GB }[$_])))?`n`nIts own uninstaller opens: follow it there. It starts $_.exe. To get the app back you'd install it again." })
            $script:did | Should -Be @('restore point: uninstalling Apple', 'uninstall: Apple.exe /remove', 'uninstall: Mango.exe /remove', 'says: Uninstalled: Apple, Mango.',
                                       'restore point: uninstalling Zebra', 'uninstall: Zebra.exe /remove', 'says: Uninstalled: Zebra.')
            @((Read-UnusedAppsState $Run.LogRoot).Apps | ForEach-Object Name) | Should -Be @('Berry')
        }
        It "opens Windows' own list for an app installed for one user" {
            $script:forUser = $true
            Mock Open-AsUser { $script:did += "opens: $Path" }
            Mock Show-UiWindow { Set-ShownTicks $Ui 0; Invoke-Click $Ui.UninstallButton; $Ui.Window.Close() }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:did[0] | Should -Be 'opens: ms-settings:appsfeatures'
            @($script:did | Where-Object { $_ -like 'uninstall:*' }) | Should -BeNullOrEmpty
        }
        It 'uninstalls nothing when the answer is <Answer>' -ForEach @(@{ Answer = 'No'; Questions = 2 }, @{ Answer = 'Cancel'; Questions = 1 }) {
            $script:answer = $Answer
            Mock Show-UiWindow { Set-ShownTicks $Ui 0, 1; Invoke-Click $Ui.UninstallButton; $Ui.Window.Close() }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:asked | Should -HaveCount $Questions
            $script:did | Should -BeNullOrEmpty
        }
        It 'drops an uninstalled app from the table also when the list cannot be saved, and says so' {
            Mock Save-UnusedAppsState { Write-Error 'the file is open elsewhere' }   # as Set-Content says it
            Mock Show-UiWindow { Set-ShownTicks $Ui 0; Invoke-Click $Ui.UninstallButton; $script:shown += Get-Shown $Ui; $Ui.Window.Close() }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:shown | Should -Be @('Mango,Apple,Berry')
            $script:did[-1] | Should -BeLike 'says: Uninstalled: Zebra.*open elsewhere*'
        }
        It 'tells two apps with the same name apart' {
            $s = Read-UnusedAppsState $Run.LogRoot
            $s.Apps[2].Name = 'Zebra'             # was Mango
            Save-UnusedAppsState $Run.LogRoot $s
            Mock Show-UiWindow { Set-ShownTicks $Ui 1; Invoke-Click $Ui.UninstallButton; $Ui.Window.Close() }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:did[1] | Should -Be 'uninstall: Mango.exe /remove'
        }
        It 'leaves the ticked ones out of the list' {
            Mock Add-LocalSettingItems { $script:did += "$Name + $($Items -join ',')" }
            Mock Show-UiWindow { Set-UiSort $Ui 0; Set-ShownTicks $Ui 1, 3; Invoke-Click $Ui.IgnoreButton; $script:shown += Get-Shown $Ui; $Ui.Window.Close() }
            Show-UnusedApps $RepoRoot | Should -BeNullOrEmpty
            $script:did[0] | Should -BeIn @('UnusedAppsIgnore + Berry,Zebra', 'UnusedAppsIgnore + Zebra,Berry')
            $script:shown | Should -Be @('Apple,Mango')
        }
    }
    It 'removes the ticked driver versions, and keeps the ones Windows refuses' {
        Mock Get-WindowsDriver { }
        Mock Select-OldDrivers {
            foreach ($d in @(@('oem1.inf', 'net.inf', '10.0', 1), @('oem2.inf', 'net.inf', '9.0', 3), @('oem3.inf', 'gpu.inf', '31.0', 2), @('oem4.inf', 'bt.inf', '2.0', 4))) {
                [pscustomobject]@{ Published = $d[0]; Name = $d[1]; Version = $d[2]; Date = $null; Class = 'x'; Provider = 'x'; Bytes = $d[3] * 1GB }
            }
        }
        Mock Invoke-UiJob { & $Command @Parameters }
        Mock Remove-DriverPackage { $script:did += "remove: $Published"; if ($Published -eq 'oem4.inf') { 'in use' } }
        Mock Show-UiWindow {
            $script:first = @($Ui.Rows.Count, $Ui.Empty.Text)
            Invoke-UiFill $Ui
            Set-UiSort $Ui 1                      # by version: bt 2.0, net 9.0, net 10.0, gpu 31.0
            Set-ShownTicks $Ui 0, 1
            Invoke-Click $Ui.RemoveButton
            $script:shown += Get-Shown $Ui
            Set-ShownTicks $Ui 1                  # net 10.0
            $script:answer = 'No'; Invoke-Click $Ui.RemoveButton
            $script:answer = 'Yes'; Invoke-Click $Ui.RemoveButton
            $script:shown += Get-Shown $Ui
            $Ui.Window.Close()
        }
        Show-OldDrivers | Should -BeNullOrEmpty
        $script:first | Should -Be @(0, 'Looking at the drivers Windows has. This takes a few seconds...')
        $script:asked | Should -HaveCount 3
        $script:asked[0] | Should -BeLike "Remove 2 old driver versions ($(Format-Size 7GB))?*"
        @($script:did | Where-Object { $_ -notlike 'says*' }) | Should -Be @('restore point: removing old driver versions', 'remove: oem2.inf', 'remove: oem4.inf', 'restore point: removing old driver versions', 'remove: oem1.inf')
        @($script:did | Where-Object { $_ -like 'says*' })[0] | Should -Be "says: Removed 1, freeing $(Format-Size 3GB).`n`nKept (still in use, or refused):`nbt.inf 2.0: in use"
        $script:shown | Should -Be @('bt.inf,net.inf,gpu.inf', 'bt.inf,gpu.inf')
    }
    It 'says when the drivers cannot be read' {
        Mock Get-WindowsDriver { throw 'The requested operation requires elevation.' }
        Mock Invoke-UiJob { & $Command @Parameters }
        Mock Show-UiWindow { Invoke-UiFill $Ui; $script:shown += $Ui.Empty.Text; $script:shown += "$($Ui.Empty.Visibility)"; $Ui.Window.Close() }
        Show-OldDrivers | Should -BeNullOrEmpty
        $script:shown | Should -Be @("Couldn't read the list of drivers: The requested operation requires elevation.", 'Visible')
    }
    It 'sends the ticked copies to the Recycle Bin, but never every copy of a file' {
        $LogRoot = Join-Path $TestTemp 'dupes-click'
        Save-StepState 'duplicate-files' ([pscustomobject]@{ Run = '2026-12-04T12:45:00'; Groups = @(
            [pscustomobject]@{ Bytes = 1GB; Count = 3; Wasted = 2GB; Paths = @('D:\c\x.mov', 'D:\a\x.mov', 'D:\b\x.mov') }
            [pscustomobject]@{ Bytes = 5GB; Count = 2; Wasted = 5GB; Paths = @('D:\z\y.iso', 'D:\d\y.iso') }) })
        Mock Remove-FileToRecycleBin { $script:did += "recycle: $Path" }
        Mock Invoke-UiJob { }
        Mock Select-GroupsWithoutCopy { }     # these files aren't real; the tests below use real ones
        Mock Show-UiWindow {
            Set-UiSort $Ui 0                      # by path: a, b, c (x.mov), d, z (y.iso)
            $script:shown += Get-Shown $Ui
            Set-ShownTicks $Ui 3, 4
            Invoke-Click $Ui.RemoveButton         # both copies of y.iso: refused
            Set-ShownTicks $Ui 0, 3
            Invoke-Click $Ui.RemoveButton
            $script:shown += Get-Shown $Ui
            Set-UiSort $Ui 0                      # the other way: c, b
            Set-ShownTicks $Ui 0
            Invoke-Click $Ui.RemoveButton
            $script:shown += Get-Shown $Ui
            $Ui.Window.Close()
        }
        Show-DuplicateFiles | Should -BeNullOrEmpty
        $script:shown | Should -Be @('D:\a\x.mov,D:\b\x.mov,D:\c\x.mov,D:\d\y.iso,D:\z\y.iso', 'D:\b\x.mov,D:\c\x.mov', '')
        $script:did[0] | Should -BeLike 'says: Leave at least one copy of each file unticked:*y.iso'
        @($script:did | Where-Object { $_ -like 'recycle*' }) | Should -Be @('recycle: D:\a\x.mov', 'recycle: D:\d\y.iso', 'recycle: D:\c\x.mov')
        $script:asked[0] | Should -Be "Send 2 copies to the Recycle Bin?`n`nYou can get them back from there until it's emptied."
    }
    Context 'the last copy of a duplicate file' {
        BeforeEach {
            $LogRoot = Join-Path $TestTemp "dupes-last-$(Get-Random)"
            [void](New-Item -ItemType Directory -Force $LogRoot)
            $script:copies = @('one.bin', 'two.bin' | ForEach-Object { $f = Join-Path $LogRoot $_; Set-Content $f 'x'; $f })
            Save-StepState 'duplicate-files' ([pscustomobject]@{ Run = '2026-12-04T12:45:00'; Groups = @([pscustomobject]@{ Bytes = 1GB; Count = 2; Wasted = 1GB; Paths = $script:copies }) })
            Mock Remove-FileToRecycleBin { $script:did += "recycle: $Path"; Remove-Item -LiteralPath $Path }
        }
        It "stays when the copy that's kept turns out to be another file" {
            Set-Content $script:copies[1] 'y'
            Mock Show-UiWindow { Set-ShownTicks $Ui 0; Invoke-Click $Ui.RemoveButton; $Ui.Window.Close() }
            Show-DuplicateFiles | Should -BeNullOrEmpty
            @($script:did | Where-Object { $_ -like 'recycle*' }) | Should -BeNullOrEmpty
            $script:did[0] | Should -BeLike 'says: Sent 0 copies*not the same as the copy you keep*'
            Test-Path $script:copies[0] | Should -BeTrue
        }
        It 'stays when the list could not be saved: the table drops the pair, and it says so' {
            Mock Save-StepState { throw 'the file is open elsewhere' }
            Mock Show-UiWindow {
                Set-ShownTicks $Ui 0
                $row = $Ui.Rows[1]
                Invoke-Click $Ui.RemoveButton
                $script:shown += $Ui.Rows.Count
                # Even a row left over from before can't be used to remove the other one.
                Set-UiRows $Ui @($row); Set-ShownTicks $Ui 0
                Invoke-Click $Ui.RemoveButton
                $Ui.Window.Close()
            }
            Show-DuplicateFiles | Should -BeNullOrEmpty
            $script:shown | Should -Be @(0)
            $script:did[0] | Should -Be "recycle: $($script:copies[0])"
            $script:did[1] | Should -BeLike 'says: Sent 1 copy to the Recycle Bin.*open elsewhere'
            $script:did[2] | Should -BeLike 'says: The list was out of date*'
            Test-Path $script:copies[1] | Should -BeTrue
        }
        It "stays when the copy that's kept isn't on the disk any more" {
            Remove-Item $script:copies[1]
            Mock Show-UiWindow { Set-ShownTicks $Ui 0; Invoke-Click $Ui.RemoveButton; $Ui.Window.Close() }
            Show-DuplicateFiles | Should -BeNullOrEmpty
            $script:asked | Should -BeNullOrEmpty
            $script:did | Should -HaveCount 1
            $script:did[0] | Should -BeLike "says: Nothing was removed.*$($script:copies[0])"
            Test-Path $script:copies[0] | Should -BeTrue
        }
    }
    It 'switches only what was changed in the startup apps' {
        $script:on = @{ Steam = $true; Alpha = $true; OneDrive = $false }
        Mock Get-StartupApps { foreach ($n in 'Steam', 'Alpha', 'OneDrive') { @{ Name = $n; Where = 'Run (you)'; Command = "$n.exe"; Enabled = $script:on[$n] } } }
        Mock Set-StartupAppEnabled { $script:did += "$($App.Name): $Enabled"; $script:on[$App.Name] = $Enabled }
        Mock Show-UiWindow {
            $script:first = @($Ui.Rows.Count, $Ui.Empty.Text)
            Invoke-UiFill $Ui
            Set-UiSort $Ui 0; Set-UiSort $Ui 0    # Steam, OneDrive, Alpha
            $Ui.List.Items[0].Ticked = $false; $Ui.List.Items[1].Ticked = $true
            Invoke-Click $Ui.ApplyButton
            $script:shown += @($Ui.List.Items | ForEach-Object Ticked)
            $Ui.List.Items[2].Ticked = $false
            Invoke-Click $Ui.ApplyButton
            $Ui.Window.Close()
        }
        Show-StartupApps | Should -BeNullOrEmpty
        # It opens before it has looked, and doesn't say then that there is nothing.
        $script:first | Should -Be @(0, 'Looking at what starts with Windows...')
        @($script:did | Where-Object { $_ -notlike 'says*' } | Sort-Object) | Should -Be @('Alpha: False', 'OneDrive: True', 'Steam: False')
        $script:did[-1] | Should -Be 'says: Switched 1 app. It counts from the next sign-in.'
        $script:shown | Should -Be @($false, $true, $true)
    }
    It 'goes back to the version of the row picked, asking first, and keeps it there if ticked' {
        $logs = Join-Path $TestTemp 'undo-click'
        $dir = Join-Path $logs 'App lists\2026-12\2026-12-04_030000'
        New-Item -ItemType Directory -Force -Path "$dir\before", "$dir\after" | Out-Null
        Set-Content "$dir\before\npm-global.json" '{"dependencies":{"aa":{"version":"1.0.0"},"bb":{"version":"2.0.0"},"cc":{"version":"3.0.0"}}}'
        Set-Content "$dir\after\npm-global.json" '{"dependencies":{"aa":{"version":"1.1.0"},"bb":{"version":"2.1.0"},"cc":{"version":"3.1.0"}}}'
        $Run = @{ LogRoot = $logs }
        Mock Show-CommandWindow { $script:did += "run: $Command"; $true }
        Mock Add-LocalSettingItems { $script:did += "$Name + $Items" }
        Mock Show-UiWindow {
            $script:shown += $Ui.List.SelectedItem.Cells[0]   # picked by the link from the report
            Set-UiSort $Ui 0; Set-UiSort $Ui 0                # cc, bb, aa
            $script:shown += $Ui.List.SelectedItem.Cells[0]
            $script:answer = 'No'; Invoke-Click $Ui.GoButton
            $script:answer = 'Yes'; Invoke-Click $Ui.GoButton
            $Ui.List.SelectedItem = $Ui.List.Items[0]; $Ui.KeepBox.IsChecked = $false
            Invoke-Click $Ui.GoButton
            $Ui.Window.Close()
        }
        Show-UndoWindow $RepoRoot '2026-12-04 03:00' 'bb' | Should -BeNullOrEmpty
        $script:shown | Should -Be @('bb', 'bb')
        $script:asked[0] | Should -Be "Put bb back to 2.0.0?`n`nThis runs:`nnpm install -g bb@2.0.0`n`nLater runs then keep it at that version."
        @($script:did | Where-Object { $_ -notlike 'says*' }) | Should -Be @('restore point: going back to bb 2.0.0', 'run: npm install -g bb@2.0.0', 'KeepPackages + bb', 'restore point: going back to cc 3.0.0', 'run: npm install -g cc@3.0.0')
    }
    It 'installs from the ticked lists of the run picked, after asking' {
        $logs = Join-Path $TestTemp 'reinstall-click'
        foreach ($x in @(@('2026-12-04_030000', 'newer'), @('2026-12-03_030000', 'older'))) {
            $dir = Join-Path $logs "App lists\2026-12\$($x[0])\after"
            New-Item -ItemType Directory -Force $dir | Out-Null
            Set-Content "$dir\npm-global.json" "{`"dependencies`":{`"$($x[1])`":{`"version`":`"1.0.0`"}}}"
            Set-Content "$dir\pip-3.12.txt" 'requests==2.31.0'
        }
        $Run = @{ LogRoot = $logs }
        Mock Show-CommandWindow { $script:did += $Command; $true }
        Mock Show-UiWindow {
            $Ui.RunBox.SelectedIndex = 1
            $Ui.SameBox.IsChecked = $true; Invoke-Click $Ui.SameBox
            $Ui.Sources.Children[1].IsChecked = $false; Invoke-Click $Ui.Sources.Children[1]
            $script:answer = 'No'; Invoke-Click $Ui.InstallButton
            $script:answer = 'Yes'; Invoke-Click $Ui.InstallButton
            $Ui.Window.Close()
        }
        Show-ReinstallWindow | Should -BeNullOrEmpty
        $script:asked | Should -HaveCount 2
        $script:did | Should -Be @("# npm`nnpm install -g older@1.0.0")
    }
    It 'makes a restore point when asked, and lists it' {
        $script:points = @([pscustomobject]@{ Created = [datetime]'2026-12-01'; Type = 'x'; Description = 'one' })
        Mock Get-RestorePoints { $script:points }
        Mock Get-RestorePointSpace { }
        Mock New-RestorePointNow { $script:points = @([pscustomobject]@{ Created = [datetime]'2026-12-02'; Type = 'x'; Description = 'two' }) + $script:points; 'Made a restore point.' }
        Mock Show-UiWindow { Invoke-Click $Ui.CreateButton; $script:shown += @($Ui.List.Items | ForEach-Object { $_.Cells[2] }); $Ui.Window.Close() }
        Show-RestorePoints | Should -BeNullOrEmpty
        $script:shown | Should -Be @('two', 'one')
        $script:did | Should -Be @('says: Made a restore point.')
    }
}

Describe 'Dashboard' {
    BeforeAll {
        function New-TestMenuData($Dashboard) { @{ Scheduled = $false; Desktop = $false; Tray = $false; Status = ''; Backups = ''; Running = $false; LastSteps = 2; Tips = @{}; Facts = @{}; Dashboard = $Dashboard } }
        $rows = @(
            [pscustomobject]@{ Run = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); Step = 'Backups'; Status = 'OK (warnings)'; Note = 'no backups found' }
            [pscustomobject]@{ Run = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); Step = 'Security status'; Status = 'OK'; Note = '' })
        $drives = @(@{ Drive = $env:SystemDrive; Label = 'Windows'; FreeGB = 100; SizeGB = 400 })
    }
    It 'shows the score, the last run and what needs a look' {
        $data = Get-DashboardData (Join-Path $TestTemp 'dash-logs') $rows $drives (Get-DefaultSettings)
        $data.LastResult | Should -Be '1 with warnings'
        @($data.Problems).Count | Should -Be 1
        $data.Problems[0].Note | Should -Be 'no backups found'
        $data.Health | Should -BeNullOrEmpty
        $data.Fresh.Score | Should -BeGreaterThan 0
        $ui = New-MenuForm $RepoRoot
        Set-MenuView $ui (New-TestMenuData $data)
        $ui.Score.Text | Should -Be "$($data.Fresh.Score)"
        $ui.HealthWhy.Text | Should -BeLike "$(100 - $data.Fresh.Score) points lost: warnings from Backups.*"
        $ui.Headline.Text | Should -Be 'Nothing failed, 1 thing needs a look'
        $text = Get-TestTexts $ui.HomeBody
        foreach ($t in 'Security', 'Backups', 'Space', 'No backups found', "$env:SystemDrive Windows", '100 GB free of 400 GB', 'See why', 'Copies of your files', 'No scheduled runs') { $text | Should -Contain $t }
        # With what the log says to do, that instead of the note.
        $more = New-TestMenuData $data; $more.Advice = @{ Backups = 'Turn on File History.' }
        Set-MenuView $ui $more
        $text = Get-TestTexts $ui.HomeBody
        $text | Should -Contain 'Turn on File History.'
        $text | Should -Not -Contain 'No backups found'
        $ui.Window.Close()
    }
    It 'puts failures first, and shows the first five of many until asked' {
        $data = Get-DashboardData (Join-Path $TestTemp 'dash-logs') $rows $drives (Get-DefaultSettings)
        $data.Problems = @(1..7 | ForEach-Object { [pscustomobject]@{ Step = "Step $_"; Status = 'OK (warnings)'; Note = "note $_" } }) + [pscustomobject]@{ Step = 'winget apps'; Status = 'FAILED (exit code 1)'; Note = '' }
        $ui = New-MenuForm $RepoRoot
        Set-MenuView $ui (New-TestMenuData $data)
        $ui.Headline.Text | Should -Be '1 step failed, 7 things need a look'
        $text = @(Get-TestTexts $ui.HomeBody)
        $text | Should -Contain "winget apps: didn't finish"
        [array]::IndexOf($text, "winget apps: didn't finish") | Should -BeLessThan ([array]::IndexOf($text, 'Note 1'))
        $text | Should -Not -Contain 'Note 7'
        $ui.AllProblems = $true
        Set-MenuView $ui $ui.HomeData
        Get-TestTexts $ui.HomeBody | Should -Contain 'Note 7'
        $ui.Window.Close()
    }
    It 'says in words when a drive is running out' {
        Get-TestTexts (New-MenuDriveCard @{ Drive = 'C:'; Label = 'A & B'; FreeGB = 5; SizeGB = 100 }) | Should -Contain '5% free, almost full. Clean up can help.'
        Get-TestTexts (New-MenuDriveCard @{ Drive = 'C:'; Label = 'A & B'; FreeGB = 15; SizeGB = 100 }) | Should -Contain '15% free, running low. Clean up can help.'
        Get-TestTexts (New-MenuDriveCard @{ Drive = 'C:'; Label = 'A & B'; FreeGB = 50; SizeGB = 100 }) | Should -Not -BeLike '*running low*'
    }
    It 'lists every page the runs wrote, and opens the one picked' {
        $root = Join-Path $TestTemp 'all-reports'
        foreach ($f in 'History.html', 'Compare.html', 'Monthly\2026-11.html', 'Monthly\2026-12.html', 'Report\2026-11\2026-11-30_030000.html', 'Report\2026-12\2026-12-28_172710.html', 'Something new\x.html') {
            New-Item -ItemType File -Force (Join-Path $root $f) | Out-Null
        }
        $history = @([pscustomobject]@{ Run = '2026-12-28 17:27'; Status = 'OK (warnings)' }, [pscustomobject]@{ Run = '2026-12-28 17:27'; Status = 'FAILED (exit code 1)' })
        $pages = @(Get-ReportPages $root $history)
        $pages.Count | Should -Be @(Get-ChildItem $root -Recurse -Filter *.html).Count
        @($pages | Where-Object Group -eq 'Months').Title | Should -Be @('December 2026', 'November 2026')
        @($pages | Where-Object Group -eq 'Runs').Title | Should -Be @('28 December 2026, 17:27', '30 November 2026, 03:00')
        @($pages | Where-Object Group -eq 'Runs')[0].Result | Should -Be '1 failed, 1 with warnings'
        ($pages | Where-Object Group -eq 'Others').Title | Should -Be 'Something new\x.html'
        @(Get-ReportPages (Join-Path $TestTemp 'no-such-folder') @()).Count | Should -Be 0

        $was = $Run.LogRoot
        $Run.LogRoot = $root
        Mock Start-Process { }
        Mock Test-IsAdmin { $false }
        Mock Show-UiWindow {
            Invoke-UiFill $Ui
            $Ui.OpenButton.IsEnabled | Should -BeFalse
            $Ui.List.SelectedItem = $Ui.Rows | Where-Object { $_.Data.Path -like '*2026-11-30_030000.html' }
            $Ui.OpenButton.IsEnabled | Should -BeTrue
            $Ui.OpenButton.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
        }
        try {
            Invoke-MenuItem (Get-MenuItems $false | Where-Object Key -eq 'reports') $RepoRoot @() | Should -BeNullOrEmpty
            Should -Invoke Show-UiWindow -Times 1 -Exactly
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*2026-11-30_030000.html' }
        } finally { $Run.LogRoot = $was }
    }
    It "opens the newest month's summary, or says there is none" {
        $was = $Run.LogRoot
        $Run.LogRoot = Join-Path $TestTemp 'month-logs'
        Mock Start-Process { }
        Mock Test-IsAdmin { $false }
        try {
            $item = Get-MenuItems $false | Where-Object Key -eq 'month'
            Invoke-MenuItem $item $RepoRoot @() | Should -BeLike 'No monthly summary yet*'
            foreach ($m in '2026-11', '2026-12') { New-Item -ItemType File -Force (Join-Path $Run.LogRoot "Monthly\$m.html") | Out-Null }
            Invoke-MenuItem $item $RepoRoot @() | Should -BeNullOrEmpty
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*2026-12.html' }
        } finally { $Run.LogRoot = $was }
    }
    It 'says when there are no runs yet' {
        $data = Get-DashboardData (Join-Path $TestTemp 'dash-none') @() @() (Get-DefaultSettings)
        $ui = New-MenuForm $RepoRoot
        Set-MenuView $ui (New-TestMenuData $data)
        $ui.Score.Text | Should -Be '?'
        $ui.Headline.Text | Should -Be 'No runs yet'
        $ui.Window.Close()
    }
    It 'says when nothing needs a look, and when the last run was long ago' {
        Get-MenuHeadline @{ LastRun = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Problems = @() } | Should -Be 'Everything is fine'
        Get-MenuHeadline @{ LastRun = '2020-01-01 03:00'; Problems = @() } | Should -Be 'No run in the last 30 days'
        $new = @{ LastRun = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Problems = @(); NotChecked = @('Security', 'Drives') }
        Get-MenuHeadline $new | Should -Be 'Not everything has been checked yet'
        (Get-MenuHeadlineTone $new).Tone | Should -Be 'Text2'
        # Areas whose checks are all left out for good don't count.
        Get-UncheckedAreas @{ 'Backups' = 'OK' } @{ DisabledSteps = @('Windows status') } | Should -Be @('Security', 'Drives')
        (Get-MenuHeadlineTone @{ LastRun = (Get-Date).ToString('yyyy-MM-dd HH:mm'); Problems = @() }).Tone | Should -Be 'Good'
        (Get-MenuHeadlineTone @{ LastRun = '2020-01-01 03:00'; Problems = @() }).Tone | Should -Be 'Warning'
        (Get-MenuHeadlineTone @{ LastRun = '2020-01-01 03:00'; Problems = @([pscustomobject]@{ Status = 'FAILED (x)' }) }).Tone | Should -Be 'Bad'
        Get-MenuHeadlineTone @{ LastRun = $null } | Should -BeNullOrEmpty
    }
    It 'shows a run time written with a dot, and one it cannot read, without stopping: <When>' -ForEach @(
        @{ When = '2026-12-28 11.27'; Shows = 'Last run * at 11:27. *' }
        @{ When = 'not a time'; Shows = 'Last run not a time. *' }
    ) {
        $dash = Get-DashboardData (Join-Path $TestTemp 'dash-dot') @([pscustomobject]@{ Run = $When; Step = 'x'; Status = 'OK'; Note = '' }) $drives (Get-DefaultSettings)
        $dash.LastRun = $When
        $dash.Health = [pscustomobject]@{ Score = 100; When = $When; Parts = @([pscustomobject]@{ Name = 'Security'; Points = 30; Of = 30; Why = '' }) }
        $ui = New-MenuForm $RepoRoot
        try {
            { Set-MenuView $ui (New-TestMenuData $dash) } | Should -Not -Throw
            $ui.LastRun.Text | Should -BeLike $Shows
            $ui.HealthWhy.Text | Should -BeLike "*Worked out $(if ($When -like '2026*') { '* at 11:27.' } else { 'not a time.' })"
        } finally { $ui.Window.Close() }
        { Get-StepTips @([pscustomobject]@{ Run = $When; Step = 'x'; Status = 'OK'; Minutes = '?'; Note = '' }) } | Should -Not -Throw
    }
    It 'shows the console again on closing only if it was visible: <Was>' -ForEach @(@{ Was = $true; Times = 1 }, @{ Was = $false; Times = 0 }) {
        Mock Update-MenuForm { }
        Mock Show-UiWindow { $Ui.Window.Close() }
        Mock Test-ConsoleVisible { $Was }
        Mock Set-ConsoleVisible { }
        Show-Menu $RepoRoot
        Should -Invoke Set-ConsoleVisible -Times $Times -Exactly -ParameterFilter { $Visible }
    }
    It 'opens at <Page> with what that page shows' -ForEach @(@{ Page = 'Home'; Only = $true }, @{ Page = 'Update'; Only = $false }) {
        Mock Update-MenuForm { }
        Mock Show-UiWindow { $Ui.Window.Close() }
        Mock Test-ConsoleVisible { $false }
        Show-Menu $RepoRoot $Page
        Should -Invoke Update-MenuForm -Times 1 -Exactly
        Should -Invoke Update-MenuForm -Times 1 -Exactly -ParameterFilter { [bool]$HomeOnly -eq $Only }
    }
    It 'is the menu, at Home' {
        Mock Show-Menu { }
        Show-Dashboard $RepoRoot | Should -BeNullOrEmpty
        Should -Invoke Show-Menu -Times 1 -Exactly -ParameterFilter { $Page -eq 'Home' }
    }
    It 'opens the last cleanup record, or says there is none' {
        Invoke-MenuItem (Get-MenuItems $false | Where-Object Key -eq 'cleanups') $RepoRoot @() | Should -BeLike 'No cleanup has been recorded yet*'
    }
}

Describe 'Settings search, Gaming Services and safety restore points' {
    It 'shows only the settings that match, from every section, and says how many in each' {
        $base = Read-Settings (Join-Path $RepoRoot 'settings.psd1') $null
        $ui = New-SettingsForm (Get-SettingsHelp (Join-Path $RepoRoot 'settings.psd1')) $base $base @()
        $shown = @(Set-SettingsFilter $ui 'battery')
        $shown | Should -Contain 'LightRunOnBattery'
        $shown | Should -Contain 'MinBatteryPercent'
        $shown | Should -Not -Contain 'ScheduleWakePC'
        $ui.Found.Text | Should -Be "$($shown.Count) found"
        ($ui.Sections.Values | ForEach-Object { [int]($_.Count.Text -replace '\D') } | Measure-Object -Sum).Sum | Should -Be $shown.Count
        foreach ($e in $ui.Editors.Values) { "$($e.Slot.Visibility)" -eq 'Visible' | Should -Be ($shown -contains $e.Name) }
        $ui.Editors.LightRunOnBattery.Control | Should -Not -BeNullOrEmpty
        $ui.UnsavedCount | Should -Be 0
        @(Set-SettingsFilter $ui 'no such words here xyz') | Should -BeNullOrEmpty
        $ui.Found.Text | Should -Be 'Nothing found'
        @(Set-SettingsFilter $ui '').Count | Should -Be (Get-DefaultSettings).Count
        $ui.Sections['Schedule'].Count.Text | Should -Be ''
        "$($ui.Sections['Schedule'].Panel.Visibility)" | Should -Be 'Visible'
        "$($ui.Sections['Checks before the run'].Panel.Visibility)" | Should -Be 'Collapsed'
        # The setting's real name finds it too.
        @(Set-SettingsFilter $ui 'MinBatteryPercent') | Should -Contain 'MinBatteryPercent'
        $ui.Window.Close()
    }
    It 'repairs Gaming Services by reinstalling it from the Store' {
        $c = Get-GamingServicesRepairCommand
        $c | Should -BeLike '*Remove-AppxPackage -AllUsers*'
        $c | Should -BeLike '*winget install --id 9MWPM2CQNLHN --source msstore*'
        Get-CrashFixHint 'GamingServices.exe' | Should -BeLike "*Repair Gaming Services*"
        Get-CrashFixHint 'other.exe' | Should -BeNullOrEmpty
    }
    It 'asks before repairing Gaming Services, and makes a restore point first' {
        Mock Get-AppxPackage { [pscustomobject]@{ Name = 'Microsoft.GamingServices' } }
        Mock New-SafetyRestorePoint { 'made' }
        Mock Show-CommandWindow { $true }
        $item = Get-MenuItems $false | Where-Object Action -eq 'RepairGaming'
        Invoke-MenuItem $item $RepoRoot @() { $false } | Should -BeNullOrEmpty
        Should -Invoke Show-CommandWindow -Times 0 -Exactly
        Invoke-MenuItem $item $RepoRoot @() { $true } | Should -BeNullOrEmpty   # its window said it
        Should -Invoke New-SafetyRestorePoint -Times 1 -Exactly
        Should -Invoke Show-CommandWindow -Times 1 -Exactly
    }
    It 'removes Gaming Services only after the Store answered, and installs it when it is gone' {
        $lines = @((Get-GamingServicesRepairCommand) -split "`n")
        [array]::IndexOf($lines, @($lines -like 'winget show*')[0]) | Should -BeLessThan ([array]::IndexOf($lines, @($lines -like '*Remove-AppxPackage*')[0]))
        Get-GamingServicesRepairCommand -Install | Should -Not -BeLike '*Remove-AppxPackage*'
        Mock New-SafetyRestorePoint { 'made' }
        Mock Show-CommandWindow { $false }
        $item = Get-MenuItems $false | Where-Object Action -eq 'RepairGaming'
        Mock Get-AppxPackage { }
        Invoke-MenuItem $item $RepoRoot @() { $true } | Should -BeNullOrEmpty
        Should -Invoke Show-CommandWindow -Times 1 -Exactly -ParameterFilter { $Command -notlike '*Remove-AppxPackage*' }
        Mock Get-AppxPackage { [pscustomobject]@{ Name = 'Microsoft.GamingServices' } }
        Invoke-MenuItem $item $RepoRoot @() { $true } | Should -BeLike '*press Repair again to install it.'
    }
    It 'makes a safety restore point only when RestorePointBeforeChanges is on' {
        Mock Enable-ComputerRestore { }
        Mock Checkpoint-Computer { }
        New-SafetyRestorePoint 'x' | Should -Be 'made'
        $Run.Settings.RestorePointBeforeChanges = $false
        try { New-SafetyRestorePoint 'x' | Should -Be 'off' } finally { $Run.Settings.RestorePointBeforeChanges = $true }
        Should -Invoke Checkpoint-Computer -Times 1 -Exactly
    }
}

Describe 'Dark theme' {
    It 'reads whether Windows uses the dark theme' { Test-DarkMode | Should -BeOfType [bool] }
}

Describe 'Saving settings without losing any' {
    BeforeEach {
        $root = Join-Path $TestTemp "save-$(Get-Random)"
        New-Item -ItemType Directory -Force $root | Out-Null
        Copy-Item (Join-Path $RepoRoot 'settings.psd1') $root
        $local = Join-Path $root 'settings.local.psd1'
        Mock Get-LocalSettingsPath { Join-Path $Root 'settings.local.psd1' }
    }
    It 'keeps a copy of a file with a typing mistake, and the menu does not write over it' {
        Set-Content -LiteralPath $local -Value "@{ MinFreeSpaceGB = 33`n  PushNotifyUrl = 'https://x }"
        { Add-LocalSettingItems $root 'KeepPackages' @('a.b') } | Should -Throw "*can't be read*"
        @(Get-ChildItem $root -Filter '*.broken-*') | Should -HaveCount 0
        $base = Read-Settings (Join-Path $root 'settings.psd1') $null
        $values = Read-Settings (Join-Path $root 'settings.psd1') $null; $values.MinFreeSpaceGB = 44
        [void](Save-LocalSettings $local $values $base)
        $kept = @(Get-ChildItem $root -Filter 'settings.local.psd1.broken-*')
        $kept | Should -HaveCount 1
        Get-Content -LiteralPath $kept[0].FullName -Raw | Should -BeLike '*MinFreeSpaceGB = 33*'
        (Read-Settings (Join-Path $root 'settings.psd1') $local).MinFreeSpaceGB | Should -Be 44
    }
    It 'keeps what the menu saved while the settings window was open' {
        $main = Join-Path $root 'settings.psd1'
        Set-Content -LiteralPath $local -Value "@{ KeepPackages = @('one') }"
        $base = Read-Settings $main $null; $current = Read-Settings $main $local
        $ui = New-SettingsForm (Get-SettingsHelp $main) $current $base @()
        $ui.MainPath = $main; $ui.LocalPath = $local; $ui.FileValues = $current
        [void](Add-LocalSettingItems $root 'KeepPackages' @('two'))
        [void](Add-LocalSettingItems $root 'UnusedAppsIgnore' @('Game'))
        Set-SettingEditor $ui.Editors['MinFreeSpaceGB'] 44
        Set-SettingEditor $ui.Editors['KeepPackages'] @('one', 'three')
        Update-SettingsView $ui
        Save-SettingsForm $ui | Should -BeTrue
        $s = Read-Settings $main $local
        $s.MinFreeSpaceGB | Should -Be 44
        $s.KeepPackages | Should -Be @('one', 'three', 'two')
        $s.UnusedAppsIgnore | Should -Be @('Game')
        $ui.Close = $true; $ui.Window.Close()
    }
    It 'refuses a line that would leave nothing out' {
        $base = Read-Settings (Join-Path $root 'settings.psd1') $null
        $ui = New-SettingsForm (Get-SettingsHelp (Join-Path $root 'settings.psd1')) $base $base @()
        foreach ($s in @($ui.Sections.Keys)) { Show-SettingsSection $ui $s }
        Set-SettingEditor $ui.Editors['WindowsUpdateSkipKBs'] @('KB5034441', 'the bad one')
        $ui.Editors['WingetExclude'].Control.Text = 'Mozilla.Firefox, Git.Git'
        $r = Get-SettingsFormValues $ui.Editors
        @($r.Problems.Keys) | Should -Be @('WindowsUpdateSkipKBs')
        $r.Values['WingetExclude'] | Should -Be @('Mozilla.Firefox', 'Git.Git')
        $ui.Editors['WingetExclude'].Control.Text = 'Mozilla Firefox'
        (Get-SettingsFormValues $ui.Editors).Problems['WingetExclude'] | Should -BeLike "needs the app's ID*"
        $ui.Close = $true; $ui.Window.Close()
    }
    It 'uses the settings of now for the schedule, and the ones from before while the file is broken' {
        $was = $Run.Settings
        try {
            Mock Register-UpdateTask { }
            Mock Test-OtherAccount { $false }
            $item = Get-MenuItems $false | Where-Object Action -eq 'Schedule'
            Set-Content -LiteralPath $local -Value "@{ ScheduleTime = '05:15' }"
            Invoke-MenuItem $item $root @() | Should -BeNullOrEmpty
            Set-Content -LiteralPath $local -Value "@{ ScheduleTime = '06"
            Invoke-MenuItem $item $root @() | Should -BeNullOrEmpty
            Should -Invoke Register-UpdateTask -Times 2 -Exactly -ParameterFilter { $Settings.ScheduleTime -eq '05:15' }
            Mock Test-OtherAccount { $true }
            Invoke-MenuItem $item $root @() | Should -BeLike "You opened this with another account's password*"
            Should -Invoke Register-UpdateTask -Times 2 -Exactly
        } finally { $Run.Settings = $was }
    }
}

Describe 'Waiting for an uninstaller' {
    It 'waits for the program and for the copy of itself it goes on in, with the window kept open' {
        $script:installed = $true
        $ui = @{ Window = @{ Content = @{ IsEnabled = $true }; IsActive = $false } }
        Mock Set-UiBusy { }
        Mock Update-UiNow { }
        Mock Get-CurrentUninstall { if ($script:installed) { @{ Text = 'x' } } }
        $script:asked = 0
        Mock Get-CimInstance { $script:asked++; if ($script:asked -ge 2) { $script:installed = $false }; [pscustomobject]@{ ProcessId = 1 } }
        Start-Uninstall @{ File = 'cmd.exe'; Arguments = '/c exit' } $ui @{ Name = 'x' }
        $script:asked | Should -Be 2
        $ui.Stays | Should -BeFalse
        Should -Invoke Set-UiBusy -Times 2 -Exactly
    }
}
