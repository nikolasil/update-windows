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
        $help['MinFreeSpaceGB'].Help | Should -Be 'The run is cancelled if C: has less free space than this, in GB.'
        $help['ScheduleDays'].Section | Should -Be 'Schedule'
    }
    It 'keeps indented example lines on lines of their own' {
        $help['PushNotifyUrl'].Help | Should -BeLike "*:`nntfy *"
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
        $base = Read-Settings (Join-Path $RepoRoot 'settings.psd1') $null
        $ui = New-SettingsForm (Get-SettingsHelp (Join-Path $RepoRoot 'settings.psd1')) $base $base
    }
    AfterAll { $ui.Form.Dispose() }

    It 'has a control for every setting, on one tab per section' {
        $ui.Editors.Count | Should -Be (Get-DefaultSettings).Count
        $ui.Form.Controls[0].TabPages.Count | Should -Be 9
    }
    It 'shows the current values, and gives them back unchanged' {
        $r = Get-SettingsFormValues $ui.Editors
        $r.Problems.Count | Should -Be 0
        @($r.Values.Keys | Where-Object { (ConvertTo-SettingText $r.Values[$_]) -ne (ConvertTo-SettingText $base[$_]) }) | Should -BeNullOrEmpty
    }
    It 'reads back what is typed or ticked' {
        & $ui.Editors.ScheduleDays.Set @('Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday')
        & $ui.Editors.ScheduleTime.Set '04:30'
        & $ui.Editors.RestartWhenNeeded.Set 'auto'
        $ui.Editors.WingetExclude.Control.Text = "Foo.Bar`r`n`r`n  Baz.Qux  "
        $ui.Editors.StepTimeouts.Control.Text = "winget apps = 90`r`nDocker cleanup=5"
        $v = (Get-SettingsFormValues $ui.Editors).Values
        $v.ScheduleDays | Should -HaveCount 7
        $v.ScheduleTime | Should -Be '04:30'
        $v.RestartWhenNeeded | Should -Be 'auto'
        $v.WingetExclude | Should -Be @('Foo.Bar', 'Baz.Qux')
        $v.StepTimeouts['winget apps'] | Should -Be 90
        $v.StepTimeouts['Docker cleanup'] | Should -Be 5
    }
    It 'reports values that do not fit' {
        $ui.Editors.StepTimeouts.Control.Text = 'winget apps = soon'
        $ui.Editors.PushNotifyUrl.Control.Text = 'ntfy.sh/topic'
        & $ui.Editors.ScheduleDays.Set @()
        $p = (Get-SettingsFormValues $ui.Editors).Problems
        @($p.Keys) | Sort-Object | Should -Be @('PushNotifyUrl', 'ScheduleDays', 'StepTimeouts')
    }
    It 'labels <Name> as "<Label>"' -ForEach @(
        @{ Name = 'MinFreeSpaceGB'; Label = 'Min free space GB' }
        @{ Name = 'ScheduleWakePC'; Label = 'Schedule wake PC' }
        @{ Name = 'WindowsUpdateSkipKBs'; Label = 'Windows update skip KBs' }
    ) { Get-SettingLabel $Name | Should -Be $Label }
}

Describe 'Menu' {
    It 'offers to turn the schedule <Word> when it is <State>' -ForEach @(
        @{ Scheduled = $true;  State = 'on';  Word = 'off'; Arg = '-Unschedule' }
        @{ Scheduled = $false; State = 'off'; Word = 'on';  Arg = '-Schedule' }
    ) {
        $item = Get-MenuItems $Scheduled | Where-Object Key -eq '8'
        $item.Label | Should -BeLike "*$Word"
        $item.Args | Should -Be @($Arg)
    }
    It 'offers to <Word> the shortcuts' -ForEach @(
        @{ On = $true; Word = 'Remove'; Action = 'NoShortcuts' }
        @{ On = $false; Word = 'Add'; Action = 'Shortcuts' }
    ) {
        $item = Get-MenuItems $false $On | Where-Object Key -eq '9'
        $item.Label | Should -BeLike "$Word*"
        $item.Action | Should -Be $Action
    }
    It 'has unique keys' {
        $keys = @(Get-MenuItems $false | ForEach-Object { $_.Key })
        @($keys | Select-Object -Unique).Count | Should -Be $keys.Count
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
    Context 'choosing options' {
        BeforeAll {
            Mock Clear-Host { }
            Mock Get-ScheduledTask { }
            Mock Get-UpdateTaskStatus { 'Not scheduled.' }
            Mock Get-RunHistory { @() }
            Mock Start-Process { }
            Mock Invoke-UpdateScript { }
            Mock Test-ShortcutsOn { $false }
            Mock Set-Shortcuts { }
            # Answers typed at the prompts, in order.
            function Invoke-MenuWith([string[]]$Typed) {
                $global:typed = [System.Collections.Generic.Queue[string]]::new([string[]]$Typed)
                Mock Read-Host { $global:typed.Dequeue() }
                Show-Menu $RepoRoot 6>$null
            }
            $Run = @{ LogRoot = Join-Path $TestTemp 'menu-logs' }
            New-Item -ItemType File -Force -Path (Join-Path $Run.LogRoot 'Report\2026-12\r.html') | Out-Null
        }
        AfterAll { Remove-Variable typed -Scope Global -ErrorAction SilentlyContinue }

        It 'opening the report (5) or the history (6) runs nothing' {
            Invoke-MenuWith '5', '6', 'Enter', 'q'
            Should -Invoke Start-Process -Times 1 -Exactly
            Should -Invoke Invoke-UpdateScript -Times 0 -Exactly
        }
        It '"Update only" with nothing typed runs nothing; with words it runs those steps' {
            Invoke-MenuWith '3', '', '3', 'winget,pip', 'Q'
            Should -Invoke Invoke-UpdateScript -Times 1 -Exactly
            Should -Invoke Invoke-UpdateScript -Times 1 -Exactly -ParameterFilter { "$Arguments" -eq '-Only winget,pip' }
        }
        It 'an unknown key runs nothing' {
            Invoke-MenuWith 'x', '', 'Q'
            Should -Invoke Invoke-UpdateScript -Times 0 -Exactly
        }
        It '9 adds the shortcuts and runs nothing' {
            Invoke-MenuWith '9', '', 'Q'
            Should -Invoke Set-Shortcuts -Times 1 -Exactly -ParameterFilter { -not $Remove }
            Should -Invoke Invoke-UpdateScript -Times 0 -Exactly
        }
        It '1 updates everything, 2 checks, 8 turns the schedule on' {
            Invoke-MenuWith '1', '2', '8', 'Q'
            Should -Invoke Invoke-UpdateScript -Times 3 -Exactly
            Should -Invoke Invoke-UpdateScript -Times 1 -Exactly -ParameterFilter { -not $Arguments.Count }
            Should -Invoke Invoke-UpdateScript -Times 1 -Exactly -ParameterFilter { "$Arguments" -eq '-Check' }
            Should -Invoke Invoke-UpdateScript -Times 1 -Exactly -ParameterFilter { "$Arguments" -eq '-Schedule' }
        }
    }
    It 'finds the newest report' {
        $logs = Join-Path $TestTemp 'menu-logs'
        $old = New-Item -ItemType File -Force -Path (Join-Path $logs 'Report\2026-11\old.html')
        $old.LastWriteTime = (Get-Date).AddDays(-5)
        New-Item -ItemType File -Force -Path (Join-Path $logs 'Report\2026-12\new.html') | Out-Null
        Split-Path (Get-LastReportPath $logs) -Leaf | Should -Be 'new.html'
        Get-LastReportPath (Join-Path $TestTemp 'nothing') | Should -BeNullOrEmpty
    }
}
