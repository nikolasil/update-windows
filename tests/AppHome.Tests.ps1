# What Home of the main window says, read without PowerShell (launcher\HomeData.cs): the same as lib\ gives for the same files.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
    Add-AppCode
    $Root = Join-Path $TestTemp 'program'
    $LogRoot = $Run.LogRoot = Join-Path $Root 'update-logs'
    [UpdateWindowsApp.App]::Use($Root, $LogRoot)
    $RealLock = [UpdateWindowsApp.Runs]::LockName
    [UpdateWindowsApp.Runs]::LockName = "Local\UpdateWindowsTest-$PID-$(Get-Random)"
    function Test-RunInProgress { $false }
    $En = [Globalization.CultureInfo]::InvariantCulture

    function Get-Ago([double]$Days) { (Get-Date).Date.AddHours(3).AddDays(-$Days).ToString('yyyy-MM-dd HH:mm', $En) }
    function New-Row([string]$When, [string]$Step, [string]$Status = 'OK', [string]$Note = '') { [pscustomobject]@{ Run = $When; Step = $Step; Status = $Status; Minutes = '1.5'; Note = $Note } }
    function Set-Text([string]$Name, [string]$Text) { $f = Join-Path $LogRoot $Name; [void][IO.Directory]::CreateDirectory((Split-Path $f)); [IO.File]::WriteAllText($f, $Text, (New-Object Text.UTF8Encoding $true)) }
    function Set-Csv([string]$Name, $Rows) { Set-Text $Name (@($Rows | ConvertTo-Csv -NoTypeInformation) -join "`r`n") }
    function Clear-Program {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force (Join-Path $LogRoot 'state') | Out-Null
        Set-Content (Join-Path $Root 'VERSION') '1.9.0'
    }
    function New-Reader($Drives = @()) {
        $r = New-Object UpdateWindowsApp.HomeReader
        $r.TaskName = "No such task $PID"; $r.TrayShortcut = Join-Path $Root 'tray.lnk'; $r.DesktopShortcuts = [string[]]@((Join-Path $Root 'a.lnk'), (Join-Path $Root 'b.lnk'))
        $list = New-Object 'Collections.Generic.List[UpdateWindowsApp.Drive]'
        foreach ($d in $Drives) { $list.Add([UpdateWindowsApp.Drive]@{ Name = $d.Drive; Label = $d.Label; FreeGB = $d.FreeGB; SizeGB = $d.SizeGB }) }
        $r.FindDrives = { , $list }.GetNewClosure()
        $r
    }
    function Invoke-InRegion([string]$Name, [scriptblock]$Do) {
        $thread = [Threading.Thread]::CurrentThread; $was = $thread.CurrentCulture
        try { $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Name); & $Do } finally { $thread.CurrentCulture = $was }
    }
    function Get-HealthText($h) { if ($h) { "$([double]$h.Score) $($h.When): $(@($h.Parts | ForEach-Object { "$($_.Name) $([double]$_.Points)/$([double]$_.Of) $($_.Why)" }) -join '; ')" } else { 'none' } }

    # What the program says, and what lib\ says.
    function Get-Theirs($Drives) {
        $ui = @{ Root = $Root; Cache = @{ Drives = $Drives; DrivesAt = Get-Date } }
        $Run.Settings = Read-Settings (Join-Path $Root 'settings.psd1') (Join-Path $Root 'settings.local.psd1')
        $d = Get-MenuData $ui; $b = $d.Dashboard
        $problems = @($b.Problems | Where-Object { $_ } | Sort-Object { "$($_.Status)" -notlike 'FAILED*' }, Step)
        Format-Home $b.LastRun $d.LastSteps $d.LastUpdates $d.LastRunText (Get-HealthText $b.Health) (Get-HealthText $b.Fresh) $problems $d.Advice $b.NotChecked $d.Notice $d.Backups
    }
    function Get-Ours($Reader) {
        $d = $Reader.Read($true)
        Format-Home $d.LastRun $d.LastSteps $d.LastUpdates $d.LastRunText (Get-HealthText $d.Health) (Get-HealthText $d.Fresh) $d.Problems $d.Advice $d.NotChecked $d.Notice $d.Backups
    }
    function Format-Home($LastRun, $Steps, $Updates, $Text, $Health, $Fresh, $Problems, $Advice, $NotChecked, $Notice, $Backups) {
        "Last: $LastRun, $Steps, $Updates"; $Text; "Saved: $Health"; "Now: $Fresh"
        foreach ($p in $Problems) { if ($p) { "$($p.Step) | $($p.Status) | $($p.Note) | $($Advice[$p.Step])" } }
        "Not checked: $($NotChecked -join ', ')"; "Notice: $($Notice.Kind) | $($Notice.Title) | $($Notice.Help)"; "Backups: $Backups"
    }

    $Drives = @(@{ Drive = $env:SystemDrive; Label = 'Windows'; FreeGB = 107.7; SizeGB = 930.5 }, @{ Drive = 'Q:'; Label = ''; FreeGB = 3; SizeGB = 500 })
    $Cases = [ordered]@{
        'nothing at all' = { }
        'a run with everything' = {
            Set-Csv 'history.csv' @(
                (New-Row (Get-Ago 8) 'Security status' 'OK (warnings)'), (New-Row (Get-Ago 8) 'System file check'), (New-Row (Get-Ago 40) 'Windows status')
                (New-Row (Get-Ago 1) 'winget apps' 'FAILED (exit code 1)' 'a "b", c'), (New-Row (Get-Ago 1) 'Backups' 'OK (warnings)' 'no backups found'), (New-Row (Get-Ago 1) 'Disk and battery health' 'OK (warnings)')
                (New-Row (Get-Ago 1) 'Windows Update'), (New-Row (Get-Ago 1) 'Defender scan' 'OK (warnings)'), (New-Row (Get-Ago 1) 'Browsers' 'OK (warnings)'))
            Set-Csv 'trends.csv' @(@((Get-Ago 8), '1.5'), @((Get-Ago 1), '2.5'), @((Get-Ago 1), '4.5') | ForEach-Object { [pscustomobject]@{ Run = $_[0]; Measure = 'Apps updated'; Item = ''; Value = $_[1] } })
            Set-Text 'state\health.json' "{`"When`": `"$(Get-Ago 1)`", `"Score`": 93, `"Parts`": [{`"Name`": `"Security`", `"Points`": 30, `"Of`": 30, `"Why`": `"`"}, {`"Name`": `"Backups`", `"Points`": 7.5, `"Of`": 15, `"Why`": `"warnings from Backups`"}]}"
            Set-Text 'state\driver-backups.json' '{"Count": 2, "Bytes": 5368709120, "Newest": "2026-12-27 03:00"}'
            Set-Text 'Backups\2026-12\2026-12-27.log' "===== Run started`r`nWARNING: an old one`r`n"
            Set-Text 'Backups\2026-12\2026-12-28.log' "===== Run started`r`nWARNING: from before`r`n===== Run started again`r`nfine`r`nWARNING:   Your files are not backed up. $('Turn it on in the settings. ' * 12)`r`nWARNING: another`r`n"
            Set-Text 'Browsers\2026-12\2026-12-28.log' "===== Run started`r`nWARNING: Chrome is old.`r`n"
        }
        'steps switched off, and little space wanted' = {
            Set-Csv 'history.csv' @((New-Row (Get-Ago 1) 'Backups'))
            Set-Content (Join-Path $Root 'settings.psd1') "@{ MinFreeSpaceGB = 10 }"
            Set-Content (Join-Path $Root 'settings.local.psd1') "@{ DisabledSteps = @('Windows status', 'Disk*', 'System*'); MinFreeSpaceGB = 200 }"
        }
        'no run for long' = { Set-Csv 'history.csv' @((New-Row (Get-Ago 45) 'Backups' 'FAILED (x)')) }
        'a new version' = { Set-Csv 'history.csv' @((New-Row (Get-Ago 1) 'Backups')); Set-Text 'state\seen-version.txt' "1.8.0`r`n" }
        'a version seen on the first page' = { Set-Text 'state\first-start.txt' "1.9.0`r`n" }
    }
}
AfterAll { $env:LOCALAPPDATA = $SavedLocal; [UpdateWindowsApp.Runs]::LockName = $RealLock; Remove-TestFolder }

Describe 'What Home reads' {
    BeforeEach { Clear-Program }
    It 'the same as before, of any run (<_>)' -ForEach 'en-US', 'el-GR', 'fi-FI', 'da-DK', 'tr-TR', 'th-TH', 'ar-SA', 'fa-IR' {
        $region = $_
        foreach ($name in $Cases.Keys) {
            Clear-Program
            . $Cases[$name]
            Invoke-InRegion $region { (Get-Ours (New-Reader $Drives)) -join "`n" | Should -BeExactly ((Get-Theirs $Drives) -join "`n") -Because $name }
        }
    }
    It 'really something, in those cases' {
        . $Cases['a run with everything']
        $d = (New-Reader $Drives).Read($true)
        "$($d.LastSteps) $($d.LastUpdates) $($d.Problems[0].Step) $($d.Health.Parts[1].Points)" | Should -Be '6 4 winget apps 7.5'
        $d.Advice['Backups'] | Should -BeLike 'Your files are not backed up. Turn it on*... (And 1 more, in its log.)'
        $d.Advice['Browsers'] | Should -Be 'Chrome is old.'
        $d.Notice.Kind | Should -Be 'updated'
    }
    It 'an installer of a newer version that waits' {
        . $Cases['no run for long']
        # (No function of lib\ from here on: with that file they use this PC's real data folder.)
        Set-Content (Join-Path $Root 'installed.txt') 'x'; New-Item -ItemType Directory (Join-Path $Root 'updates') | Out-Null
        Set-Content (Join-Path $Root 'updates\UpdateWindows-Setup-1.10.0.exe') 'x'; Set-Content (Join-Path $Root 'updates\UpdateWindows-Setup-0.1.0.txt') 'x'
        $n = (New-Reader).Read($true).Notice
        "$($n.Kind): $($n.Title). $($n.Help)" | Should -Be 'waiting: Version 1.10.0 of Update Windows was not installed. You still have version 1.9.0, and it works. Try again now, or the next full run does.'
        Set-Content (Join-Path $Root 'VERSION') '1.10.0'
        (New-Reader).Read($true).Notice.Kind | Should -Be 'updated'
        [UpdateWindowsApp.HomeReader]::VersionSeen()
        (New-Reader).Read($true).Notice | Should -BeNullOrEmpty
        Get-Content (Join-Path $LogRoot 'state\seen-version.txt') | Should -Be '1.10.0'
    }
    It 'files again only when they changed, and says what changed' {
        . $Cases['a run with everything']
        $r = New-Reader $Drives
        $a = $r.Read($false); $b = $r.Read($false)
        [object]::ReferenceEquals($a.Problems, $b.Problems) | Should -BeTrue
        $b.Stamp | Should -Be $a.Stamp
        Set-Csv 'history.csv' @((New-Row (Get-Ago 0) 'Backups'))
        $c = $r.Read($false)
        $c.Problems.Count | Should -Be 0; $c.Stamp | Should -Not -Be $a.Stamp
        New-Item -ItemType Directory (Join-Path $Root 'my-steps') | Out-Null; Set-Content (Join-Path $Root 'my-steps\1.ps1') 'x'
        $r.Read($false).StepStamp | Should -Not -Be $c.StepStamp
        Set-Content (Join-Path $Root 'b.lnk') 'x'; Set-Content (Join-Path $Root 'tray.lnk') 'x'
        $d = $r.Read($false)
        "$($d.Desktop) $($d.Tray) $($d.Scheduled) $($d.Running)" | Should -Be 'True True False False'
    }
    It 'in next to no time when nothing changed' {
        . $Cases['a run with everything']
        $r = New-Reader $Drives
        [void]$r.Read($false)
        $clock = [Diagnostics.Stopwatch]::StartNew()
        foreach ($i in 1..50) { [void]$r.Read($false) }
        $clock.ElapsedMilliseconds / 50 | Should -BeLessThan 20
    }
    It 'takes the settings that PowerShell read, until the files change' {
        $local = Join-Path $Root 'settings.local.psd1'
        Set-Content $local "@{ MinFreeSpaceGB = 5 }"
        $r = New-Reader $Drives
        $r.Read($false).Fresh.Score | Should -BeGreaterThan 0
        $r.Correct([UpdateWindowsApp.HomeReader]::SettingsStamp(), (New-Object 'Collections.Generic.List[string]'), 500)
        $r.Read($false).Fresh.Score | Should -Be 0
        Set-Content $local "@{ MinFreeSpaceGB = 15 }"
        $r.Read($false).Fresh.Score | Should -BeGreaterThan 0
    }
    It 'files that are broken, without an error: <_>' -ForEach '', '{', '{"Score": 5, "Parts": [{"Name": 3', '{"Score": 5, "Parts": 7}', '{"Score": 5, "Parts": [1, null, {}]}', '{"Count": 1, "Newest": null}', '"', "a,b`r`n1" {
        foreach ($n in 'state\health.json', 'state\driver-backups.json', 'state\seen-version.txt', 'history.csv', 'trends.csv') { Set-Text $n $_ }
        { (New-Reader).Read($true) } | Should -Not -Throw
    }
    It 'whether it is the first time' {
        [UpdateWindowsApp.HomeReader]::FirstStart() | Should -BeTrue
        (New-Reader).Read($true).Notice | Should -BeNullOrEmpty
        Save-FirstStartMark $Root
        [UpdateWindowsApp.HomeReader]::FirstStart() | Should -Be (Test-FirstStart $Root)
        [UpdateWindowsApp.HomeReader]::FirstStart() | Should -BeFalse
    }
    It 'the quiet hours, as the runs do' {
        foreach ($range in '22:00-07:00', '7:30-12:00', '08:00-08:00', '', 'x') {
            foreach ($t in '00:00', '06:59', '07:00', '07:30', '11:59', '12:00', '21:59', '22:00') { $at = [datetime]"2026-12-01 $t"; [UpdateWindowsApp.HomeReader]::Quiet($range, $at) | Should -Be (Test-QuietHours $range $at) -Because "$range $t" }
        }
        [UpdateWindowsApp.HomeReader]::QuietHours() | Should -Be (Get-DefaultSettings).QuietHours
        Set-Content (Join-Path $Root 'settings.local.psd1') "@{ QuietHours = '1:00-2:00' }"
        [UpdateWindowsApp.HomeReader]::QuietHours() | Should -Be '1:00-2:00'
        Set-Content (Join-Path $Root 'settings.local.psd1') "@{ QuietHours = '' }"
        [UpdateWindowsApp.HomeReader]::QuietHours() | Should -BeExactly ''
    }
}

Describe 'The schedule in words' {
    It 'as before' {
        $now = Get-Date
        foreach ($state in 'Ready', 'Disabled') { foreach ($next in $null, $now.Date.AddDays(3).AddHours(3)) { foreach ($code in 0, 267009, 267011, 1, -2147020576, -2147024891) {
            $t = [UpdateWindowsApp.UpdateTask]@{ There = $true; On = $state -eq 'Ready'; Next = $next; Last = $now.AddDays(-1); Result = $code }
            $line = "Scheduled: $state, last run $($now.AddDays(-1).ToString('yyyy-MM-dd HH:mm')) (result $code)"
            [UpdateWindowsApp.Menu]::ScheduleText($t, $now) | Should -BeExactly (Get-ScheduleText $true $next $line)
        } } }
        [UpdateWindowsApp.Menu]::ScheduleText((New-Object UpdateWindowsApp.UpdateTask), $now) | Should -BeExactly (Get-ScheduleText $false $null '')
    }
}
