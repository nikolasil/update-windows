# Settings checks (lib\Settings.ps1) and what the windows list (lib\WindowData.ps1).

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

Describe 'What the settings page says' {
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

Describe 'What the main window lists' {
    It 'puts steps under Updates, Checks and Cleanup' {
        $groups = Get-StepGroups @(@{ Name = 'a'; File = '010-a.ps1' }, @{ Name = 'b'; File = '800-b.ps1' }, @{ Name = 'c'; File = '900-c.ps1' }, @{ Name = 'mine'; File = 'mine.ps1' })
        @($groups | ForEach-Object { "$($_.Name): $($_.Steps -join ',')" }) | Should -Be @('Updates: a,mine', 'Checks: b', 'Cleanup: c')
        @($groups | Where-Object { -not $_.About }) | Should -BeNullOrEmpty
    }
    Context 'what the buttons do' {
        BeforeAll {
            Mock Start-Process { }
            Mock Test-IsAdmin { $false }
            Mock Start-App { }
            Mock Set-Shortcut { }
            $Run = @{ LogRoot = Join-Path $TestTemp 'menu-logs' }
            New-Item -ItemType File -Force -Path (Join-Path $Run.LogRoot 'Report\2026-12\r.html') | Out-Null
        }
        It 'passes the options the way update.ps1 reads them' {
            # Run the command the menu builds, with update.ps1 replaced by a script that echoes what it gets.
            $echo = Join-Path $TestTemp 'echo args.ps1'
            Set-Content -LiteralPath $echo -Value 'param([string[]]$Only, [switch]$List) "List=$List Only=$($Only -join ''|'')"'
            $run = { param($Options) & cmd.exe /d /c "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$echo`" $(ConvertTo-OptionText $Options)" }
            & $run @('-List') | Should -Be 'List=True Only='
            & $run @('-Only', "winget,it's") | Should -Be "List=False Only=winget,it's"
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

Describe 'Settings search, Gaming Services and safety restore points' {
    It 'repairs Gaming Services by reinstalling it from the Store' {
        $c = Get-GamingServicesRepairCommand
        $c | Should -BeLike '*Remove-AppxPackage -AllUsers*'
        $c | Should -BeLike '*winget install --id 9MWPM2CQNLHN --source msstore*'
        Get-CrashFixHint 'GamingServices.exe' | Should -BeLike "*Repair Gaming Services*"
        Get-CrashFixHint 'other.exe' | Should -BeNullOrEmpty
    }
    Context 'the other repairs' {
        BeforeAll { function Invoke-Repair([string]$What) { $was = $env:SystemRoot; $env:SystemRoot = $TestDrive; try { & ([scriptblock]::Create((Get-RepairCommand $What))) } finally { $env:SystemRoot = $was } } }
        BeforeEach {
            $script:done = @()
            Mock Start-Sleep { }
            Mock Start-Service { $script:done += "start $Name" }
            Mock Stop-Service { $script:done += "stop $($Name -join ' ')" }
        }
        Context 'Windows Update' {
            BeforeEach {
                Mock Get-Service { [pscustomobject]@{ Name = 'BITS'; Status = 'Stopped' }, [pscustomobject]@{ Name = 'wuauserv'; Status = $(if ($script:done.Count) { 'Stopped' } else { 'Running' }) } }
                Mock New-Object { throw 'no look' } -ParameterFilter { $ComObject }
                foreach ($f in 'Download\a\b.cab', 'DataStore\DataStore.edb', 'Download.old\left.cab', 'ReportingEvents.log') { [void](New-Item -ItemType File -Force "$TestDrive\SoftwareDistribution\$f") }
            }
            It 'empties what it downloaded and its list, and starts what was running' {
                $said = @(Invoke-Repair 'update')
                (Get-ChildItem "$TestDrive\SoftwareDistribution").Name | Should -Be 'ReportingEvents.log'
                $done | Should -Be 'stop UsoSvc BITS wuauserv', 'start wuauserv'
                $said[-1] | Should -Be 'Windows looks for updates by itself later.'
            }
            It 'says so when its files stay in use, with everything running and in its place again' {
                Mock Rename-Item { throw 'in use.' }
                { Invoke-Repair 'update' } | Should -Throw '*still using its files: in use.*'
                Test-Path "$TestDrive\SoftwareDistribution\Download\a\b.cab" | Should -BeTrue
                Test-Path "$TestDrive\SoftwareDistribution\DataStore\DataStore.edb" | Should -BeTrue
                $done[-1] | Should -Be 'start wuauserv'
            }
        }
        Context 'printing' {
            BeforeEach {
                $script:spooler = [pscustomobject]@{ Name = 'Spooler'; StartType = 'Automatic'; DependentServices = @([pscustomobject]@{ Name = 'Fax'; Status = 'Running' }, [pscustomobject]@{ Name = 'Other'; Status = 'Stopped' }) }
                $spooler | Add-Member ScriptMethod WaitForStatus { $script:done += "waits for $($args[0])" }
                Mock Get-Service { $script:spooler }
                Mock Get-ItemProperty { [pscustomobject]@{ DefaultSpoolDirectory = "$TestDrive\spool" } } -ParameterFilter { $Name -eq 'DefaultSpoolDirectory' }
                foreach ($f in '1.SPL', '1.SHD', '2.SPL', 'mine.txt') { [void](New-Item -ItemType File -Force "$TestDrive\spool\$f") }
            }
            It 'throws away only what waits to be printed' {
                @(Invoke-Repair 'print') | Should -Contain 'Waiting to be printed, and removed: 2.'
                (Get-ChildItem "$TestDrive\spool").Name | Should -Be 'mine.txt'
                $done | Should -Be 'stop Spooler', 'waits for Stopped', 'start Spooler', 'start Fax'
            }
            It 'starts it again when that fails' {
                Mock Remove-Item { throw 'in use' }
                { Invoke-Repair 'print' } | Should -Throw 'in use'
                $done | Select-Object -Last 2 | Should -Be 'start Spooler', 'start Fax'
            }
            It 'leaves printing off when someone switched it off' {
                $spooler.StartType = 'Disabled'
                { Invoke-Repair 'print' } | Should -Throw '*nothing was changed*'
                $done.Count | Should -Be 0
                Test-Path "$TestDrive\spool\1.SPL" | Should -BeTrue
            }
        }
        Context 'the Store' {
            BeforeEach {
                $script:store = [pscustomobject]@{ InstallLocation = 'C:\Store' }
                Mock Get-AppxPackage { $script:store }
                Mock Add-AppxPackage { $script:done += "set up $Path$Register" }
                Mock Start-Process { $script:done += "$(Split-Path $FilePath -Leaf) $ArgumentList".Trim(); $p = [pscustomobject]@{ Id = 1 }; $p | Add-Member ScriptMethod WaitForExit { $true } -PassThru }
            }
            It 'is set up again and its cache emptied' { [void](Invoke-Repair 'store'); $done[-1] | Should -Be 'wsreset.exe'; Should -Invoke Add-AppxPackage -Times 1 -Exactly }
            It 'is installed when it is missing' { $script:store = $null; [void](Invoke-Repair 'store'); $done | Should -Be 'wsreset.exe -i' }
        }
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
    It 'reads back what it wrote, whatever the quotes: <Text>' -ForEach @(
        @{ Text = "Bob$([char]0x2019)s app" }, @{ Text = "$([char]0x2018)a$([char]0x2019)$([char]0x2019)" }, @{ Text = "it's `"x`" `$y ``z" }, @{ Text = "$([char]0x201A)$([char]0x201B)'" }, @{ Text = "$([char]0x3B1) $([char]0x201C)b$([char]0x201D)" }
    ) {
        Add-LocalSettingItems $root 'KeepPackages' @($Text, 'other') | Should -Be @($Text, 'other')
        $s = Read-Settings (Join-Path $root 'settings.psd1') $local
        $SettingsUnreadable | Should -BeNullOrEmpty
        $s.KeepPackages | Should -Be @($Text, 'other')
        [void](Save-LocalSettings $local @{ StepTimeouts = @{ $Text = 5 } } @{ StepTimeouts = @{} })
        (Read-Settings (Join-Path $root 'settings.psd1') $local).StepTimeouts[$Text] | Should -Be 5
    }
    It 'saves a change of capitals only' {
        [void](Save-LocalSettings $local @{ PushNotifyUrl = 'https://x/abc' } @{ PushNotifyUrl = 'https://x/AbC' })
        Get-Content $local -Raw | Should -BeLike '*x/abc*'
    }
    It 'imports nothing from a file that is broken, gone or something else' {
        $main = Join-Path $root 'settings.psd1'; $file = Join-Path $root 'import.psd1'
        { Import-SettingsFile $file $main } | Should -Throw "*isn't there*"
        Set-Content $file "@{ MinFreeSpaceGB = 'x }"
        { Import-SettingsFile $file $main } | Should -Throw "it can't be read: import.psd1*"
        Set-Content $file "@{ RootModule = 'x.psm1'; Author = 'y' }"
        { Import-SettingsFile $file $main } | Should -Throw '*no settings of Update Windows*'
        Set-Content $file '@{ }'
        (Import-SettingsFile $file $main).Values.Count | Should -Be (Get-DefaultSettings).Count
        Set-Content $file "@{ MinFreeSpaceGB = 33; Banana = 1 }"
        $r = Import-SettingsFile $file $main
        $r.Values.MinFreeSpaceGB | Should -Be 33; @($r.Problems).Count | Should -Be 1
    }
    It 'loses nothing when two programs save at the same time' {
        $line = { param($Setting) "`$env:LOCALAPPDATA = '$TestTemp'; . '$RepoRoot\lib\Paths.ps1'; . '$RepoRoot\lib\StepHelpers.ps1'; . '$RepoRoot\lib\Session.ps1'; . '$RepoRoot\lib\Settings.ps1'; function Get-LocalSettingsPath { '$local' }; foreach (`$i in 1..15) { [void](Add-LocalSettingItems '$root' '$Setting' @(`"n`$i`")) }" }
        $both = foreach ($n in 'KeepPackages', 'UnusedAppsIgnore') { Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((& $line $n)))) }
        $both | ForEach-Object { $_.WaitForExit(60000) | Should -BeTrue; $_.Dispose() }
        $s = Read-Settings (Join-Path $root 'settings.psd1') $local
        @($s.KeepPackages | Where-Object { $_ -match '^n\d+$' }).Count | Should -Be 15
        @($s.UnusedAppsIgnore | Where-Object { $_ -match '^n\d+$' }).Count | Should -Be 15
    }
}
