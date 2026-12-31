# What the icon by the clock knows and says (launcher\Status.cs), and its picture (launcher\StatusIcon.cs).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-Type -AssemblyName System.Drawing
    Add-AppCode
    # A program folder of its own, with the logs beside it as in a git copy.
    $Root = Join-Path $TestTemp 'program'
    $LogRoot = $Run.LogRoot = Join-Path $Root 'update-logs'
    [UpdateWindowsApp.App]::Use($Root, $LogRoot)
    $RealLock = [UpdateWindowsApp.Runs]::LockName
    [UpdateWindowsApp.Runs]::LockName = "Local\UpdateWindowsTest-$PID-$(Get-Random)"   # a real run may be going on
    $History = Join-Path $LogRoot 'history.csv'

    function Get-Ago([double]$Days, [string]$Format = 'yyyy-MM-dd HH:mm') { (Get-Date).Date.AddHours(3).AddDays(-$Days).ToString($Format, [Globalization.CultureInfo]::InvariantCulture) }
    function New-Row([string]$When, [string]$Step, [string]$Status = 'OK', [string]$Note = '') { [pscustomobject]@{ Run = $When; Step = $Step; Status = $Status; Minutes = '1.5'; Note = $Note } }
    function Set-History($Rows) { Set-HistoryText (@($Rows | ConvertTo-Csv -NoTypeInformation) -join "`r`n") }
    function Set-HistoryText([string]$Text) { [IO.File]::WriteAllText($History, $Text, (New-Object Text.UTF8Encoding $true)) }
    function Set-State([string]$Name, [string]$Text) { [IO.File]::WriteAllText((Join-Path $LogRoot "state\$Name"), $Text, (New-Object Text.UTF8Encoding $true)) }
    function Clear-Program {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force (Join-Path $LogRoot 'state') | Out-Null
    }
    # A reader that finds no schedule and no shortcut of this PC.
    function New-Reader { $r = New-Object UpdateWindowsApp.StatusReader; $r.TaskName = "No such task $PID"; $r.Shortcut = Join-Path $TestTemp 'none.lnk'; $r }
    function Get-Private($Of, [string]$Name) { $Of.GetType().GetField($Name, 'NonPublic, Instance') }
    function Invoke-InRegion([string]$Name, [scriptblock]$Do) {
        $thread = [Threading.Thread]::CurrentThread; $was = $thread.CurrentCulture
        try { $thread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($Name); & $Do } finally { $thread.CurrentCulture = $was }
    }
    $Regions = 'en-US', 'el-GR', 'fi-FI', 'th-TH', 'ar-SA', 'fa-IR', 'da-DK', 'tr-TR'

    # Histories to try, by name: what's in the file ($null: there's none).
    $csv = { param($Rows) @($Rows | ConvertTo-Csv -NoTypeInformation) -join "`r`n" }
    $Now = Get-Ago 0; $Before = Get-Ago 1; $head = '"Run","Step","Status","Minutes","Note"'
    $Histories = [ordered]@{
        'no file' = $null
        'empty' = ''
        'only the names' = "$head`r`n"
        'all OK' = & $csv @((New-Row $Now 'winget apps'), (New-Row $Now 'Windows Update'))
        'nothing about security' = & $csv @((New-Row $Now 'winget apps'), (New-Row $Now 'Backups'))
        'security long ago' = & $csv @((New-Row (Get-Ago 45) 'Security status'), (New-Row $Now 'Backups'))
        'one warning' = & $csv @((New-Row $Now 'winget apps' 'OK (warnings)' 'a, "b"'), (New-Row $Now 'Windows Update'))
        'two warnings' = & $csv @((New-Row $Now 'b' 'OK (warnings)'), (New-Row $Now 'a' 'OK (warnings)'))
        'one failed' = & $csv @((New-Row $Now 'winget apps' 'FAILED (exit code 1)' "two`r`nlines"), (New-Row $Now 'Windows Update'))
        'failed and warnings' = & $csv @((New-Row $Now 'c' 'FAILED (x)'), (New-Row $Now 'B' 'FAILED (y)'), (New-Row $Now 'a' 'OK (warnings)'), (New-Row $Now 'd' 'OK (warnings)'))
        'failed before, fine now' = & $csv @((New-Row $Before 'a' 'FAILED (x)'), (New-Row $Before 'b' 'FAILED (x)'), (New-Row $Now 'a'))
        'failed too long ago' = & $csv @((New-Row (Get-Ago 31) 'a' 'FAILED (x)'), (New-Row (Get-Ago 30) 'b' 'OK (warnings)'), (New-Row $Now 'Windows Update'))
        'no run for long' = & $csv @((New-Row (Get-Ago 40) 'a'), (New-Row (Get-Ago 40) 'Windows Update'))
        'not in order' = & $csv @((New-Row $Now 'a' 'FAILED (x)'), (New-Row $Before 'a'), (New-Row $Now 'a' 'OK (warnings)' 'the later one'), (New-Row $Before 'z'))
        'the same step in other letters' = & $csv @((New-Row $Before 'Winget Apps' 'FAILED (x)'), (New-Row $Now 'winget apps'))
        'the region''s dots' = & $csv @((New-Row (Get-Ago 0 'yyyy-MM-dd HH.mm') 'a' 'FAILED (x)'), (New-Row (Get-Ago 1 'yyyy-MM-dd HH.mm') 'a'))
        'dates from Excel' = & $csv @((New-Row (Get-Ago 0 'dd/MM/yyyy HH:mm') 'a' 'FAILED (x)'), (New-Row (Get-Ago 1 'M/d/yyyy H:mm') 'b' 'OK (warnings)'), (New-Row 'soon' 'c'), (New-Row '' 'd'))
        'a year of another calendar' = & $csv @((New-Row "2569-12-01 03:00" 'a' 'OK (warnings)'), (New-Row $Now 'b' 'FAILED (x)'))
        'other columns' = "Note,extra,status,RUN,Step`r`n`"x`",1,OK (warnings),$Now,a,more`r`n,2,OK,$Now,b"
        'no Run column' = "Step,Status`r`na,OK"
        'odd quotes and blanks' = "Run, Step,Status,Note`r`n$Now , `"a `"`"b`"`"`" z,FAILED `"r,s`",x`r`n`r`n`t$Now,`tc `t,OK,`"q`"  `n$Now,d,`"OK (warnings)`" ,a`rb`r`n"
        'cut off in a row' = "$head`r`n`"$Now`",`"a`",`"OK`",`"1`",`"`"`r`n`"$Now`",`"b"
        'cut off after a time' = "$head`r`n`"$Now`",`"a`",`"OK`",`"1`",`"`"`r`n`"$Now`""
        'cut off in a time' = "$head`r`n`"$Now`",`"a`",`"OK`",`"1`",`"`"`r`n`"2026-1"
        'not a csv at all' = "$([char]0)$([char]1)PK$([char]0xFFFD)`"`"`"`n{`"a`": [1, 2"
        'other letters' = & $csv @((New-Row $Now "$([char]0x3B1)$([char]0xDF)" 'FAILED (x)' "$([char]0x4E2D)"), (New-Row $Now "$([char]0x391)$([char]0x3B2)" 'OK (warnings)'))
    }
}
AfterAll { [UpdateWindowsApp.Runs]::LockName = $RealLock; Remove-TestFolder }

Describe 'What the icon says' {
    BeforeEach { Clear-Program }
    It '<Color> for <Case>' -ForEach @(
        @{ Case = 'no runs'; Rows = @(); Color = 'gray'; Text = 'Update Windows: no runs yet' }
        @{ Case = 'all OK'; Rows = @('OK', 'OK'); Color = 'green'; Text = "Update Windows`nLast run 2026-12-02 03:00`nall OK" }
        @{ Case = 'a health score'; Rows = @('OK'); Health = 87; Color = 'green'; Text = "PC health 87/100`nLast run 2026-12-02 03:00`nall OK" }
        @{ Case = 'a score of 0'; Rows = @('OK'); Health = 0; Color = 'green'; Text = "PC health 0/100`nLast run 2026-12-02 03:00`nall OK" }
        @{ Case = 'warnings'; Rows = @('OK', 'OK (warnings)', 'OK (warnings)'); Color = 'yellow'; Text = "Update Windows`nLast run 2026-12-02 03:00`n2 with warnings" }
        @{ Case = 'a failed step'; Rows = @('OK (warnings)', 'FAILED (x)'); Color = 'red'; Text = "Update Windows`nLast run 2026-12-02 03:00`n1 failed" }
        @{ Case = 'a run that just started'; Rows = @('FAILED (x)'); Running = $true; Color = 'blue'; Text = 'Update Windows: a run is going on...' }
        @{ Case = 'a step of a run'; Rows = @(); Step = 'winget apps'; Running = $true; Color = 'blue'; Text = "Update Windows: running`nStep 5 of 26`nwinget apps" }
        @{ Case = 'a long step'; Rows = @(); Step = "$('x' * 22) $('y' * 20)"; Running = $true; Color = 'blue'; Text = "Update Windows: running`nStep 5 of 26`n$('x' * 22)..." }
        @{ Case = 'a step that just fits'; Rows = @(); Step = 'x' * 26; Running = $true; Color = 'blue'; Text = "Update Windows: running`nStep 5 of 26`n$('x' * 26)" }
    ) {
        $s = New-Object UpdateWindowsApp.Status
        foreach ($r in $Rows) { $s.Last.Add([UpdateWindowsApp.RunRow]@{ Run = '2026-12-02 03:00'; Step = 'a'; Status = $r }) }
        $s.Health = $Health; $s.Running = [bool]$Running
        if ($Step) { $s.Progress = [UpdateWindowsApp.RunProgress]@{ Step = $Step; Number = 5; Total = 26 } }
        [UpdateWindowsApp.Words]::Color($s) | Should -Be $Color
        [UpdateWindowsApp.Words]::Tooltip($s) | Should -Be $Text
        $Text.Length | Should -BeLessOrEqual 63
    }
    It 'sees a run going on while it holds the lock' {
        [UpdateWindowsApp.Runs]::Going() | Should -BeFalse
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try { [UpdateWindowsApp.Runs]::Going() | Should -BeTrue } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        [UpdateWindowsApp.Runs]::Going() | Should -BeFalse
    }
    It 'holds on to the lock and the task that the runs have' {
        $RealLock | Should -Be 'Global\UpdateWindowsScript'
        (New-Object UpdateWindowsApp.StatusReader).TaskName | Should -Be $TaskName
        (New-Object UpdateWindowsApp.StatusReader).Shortcut | Should -Be (Join-Path ([Environment]::GetFolderPath('Startup')) 'Update Windows tray.lnk')
    }
    It 'asks a run to stop, where the run looks for it' {
        Remove-Item (Join-Path $LogRoot 'state')
        Test-StopRequested | Should -BeFalse
        Invoke-InRegion 'th-TH' { [UpdateWindowsApp.Runs]::AskToStop() }
        Test-StopRequested | Should -BeTrue
        ([datetime](Get-Content (Get-StopRequestPath)) - (Get-Date)).TotalMinutes | Should -BeGreaterThan -1
    }
}

Describe 'The words of the windows' {
    BeforeEach { Clear-Program }
    It 'the same time in words (<_>)' -ForEach 'en-US', 'el-GR', 'fi-FI', 'th-TH', 'ar-SA' {
        Invoke-InRegion $_ {
            $now = [datetime]'2026-12-28T17:27:00'
            foreach ($d in -800, -362, -361, -30, -7, -6, -2, -1, 0, 1, 2, 6, 7, 30) {
                foreach ($h in 0, 17.4, 23.99) { $when = $now.Date.AddDays($d).AddHours($h); [UpdateWindowsApp.Words]::When($when, $now) | Should -Be (Format-When $when $now) }
            }
            [UpdateWindowsApp.Words]::When($now.AddDays(-1), $now) | Should -Be 'yesterday at 17:27'
        }
    }
    It 'the same progress (<_>)' -ForEach 'en-US', 'el-GR', 'fi-FI', 'th-TH', 'ar-SA' {
        Invoke-InRegion $_ {
            $now = [datetime]'2026-12-28T17:27:00'
            foreach ($m in -5, 0, 0.9, 1, 2.99, 61, 12345) {
                $p = [pscustomobject]@{ Step = 'winget apps'; Number = 5; Total = 26; StepStarted = $now.AddMinutes(-$m).ToString('s') }
                [UpdateWindowsApp.Words]::Progress([UpdateWindowsApp.RunProgress]@{ Step = $p.Step; Number = 5; Total = 26; StepStarted = $p.StepStarted }, $now) | Should -Be (Format-RunProgress $p $now)
            }
        }
    }
    It 'the same status as Home, from any history (<_>)' -ForEach 'en-US', 'el-GR', 'fi-FI', 'th-TH', 'ar-SA', 'fa-IR', 'da-DK', 'tr-TR' {
        Set-State 'health.json' '{"When": "2026-12-02 03:00", "Score": 87, "Parts": [{"Name": "Score", "Why": "\"Score\": 5"}]}'
        Invoke-InRegion $_ {
            foreach ($name in $Histories.Keys) {
                Remove-Item -LiteralPath $History -ErrorAction SilentlyContinue
                if ($null -ne $Histories[$name]) { Set-HistoryText $Histories[$name] }
                $s = (New-Reader).Read($true)
                $d = Get-DashboardData $LogRoot @(Get-RunHistory) @() (Get-DefaultSettings)
                $show = { param($x) @(@($x.Problems) | ForEach-Object { "$($_.Step)|$($_.Status)|$($_.Note)" }) -join '; ' }
                "$($s.LastRun) - $($s.LastResult)" | Should -BeExactly "$($d.LastRun) - $($d.LastResult)" -Because $name
                & $show $s | Should -BeExactly (& $show $d) -Because $name
                $s.SecurityUnchecked | Should -Be ($d.NotChecked -contains 'Security') -Because $name
                [UpdateWindowsApp.Words]::Headline($s) | Should -BeExactly (Get-MenuHeadline $d) -Because $name
                $s.Health | Should -Be $d.Health.Score
            }
        }
    }
    It '"<Headline>"' -ForEach @(
        @{ Name = 'no file'; Headline = 'No runs yet' }
        @{ Name = 'one failed'; Headline = '1 step failed' }
        @{ Name = 'failed and warnings'; Headline = '2 steps failed, 2 things need a look' }
        @{ Name = 'one warning'; Headline = 'Nothing failed, 1 thing needs a look' }
        @{ Name = 'two warnings'; Headline = 'Nothing failed, 2 things need a look' }
        @{ Name = 'no run for long'; Headline = 'No run in the last 30 days' }
        @{ Name = 'nothing about security'; Headline = 'Not everything has been checked yet' }
        @{ Name = 'all OK'; Headline = 'Everything is fine' }
    ) {
        if ($Histories[$Name]) { Set-HistoryText $Histories[$Name] }
        [UpdateWindowsApp.Words]::Headline((New-Reader).Read($true)) | Should -Be $Headline
    }
}

Describe 'What it reads' {
    BeforeEach { Clear-Program }
    It 'nothing at all' {
        Remove-Item -LiteralPath $Root -Recurse -Force
        $s = (New-Reader).Read($true)
        "$($s.Last.Count) $($s.LastResult)" | Should -Be '0 no runs yet'
        foreach ($k in 'Health', 'Progress', 'LastRun', 'Report', 'HistoryPage', 'NextRun') { $s.$k | Should -BeNullOrEmpty -Because $k }
        $s.ScheduleOn | Should -Be $false; $s.ScheduleOn | Should -Not -BeNullOrEmpty
        $s.SignIn | Should -BeFalse
        $s.Admin | Should -Be (Test-IsAdmin)
    }
    It 'only what the icon needs, without the panel' {
        Set-History (New-Row $Now 'a' 'FAILED (x)')
        Set-State 'health.json' '{"Score": 70}'
        $s = (New-Reader).Read($false)
        "$($s.Last.Count) $($s.Health) $($s.LastRun) $($s.Problems.Count) $($s.ScheduleOn)" | Should -Be '1 70  0 '
    }
    It 'the history only when it changed, or the day did' {
        Set-History (New-Row $Now 'a')
        $r = New-Reader
        $r.Read($false).Last.Count | Should -Be 1
        $kept = Get-Private $r 'last'; $stamp = Get-Private $r 'historyStamp'
        $nothing = New-Object 'Collections.Generic.List[UpdateWindowsApp.RunRow]'
        $kept.SetValue($r, $nothing)
        $r.Read($false).Last.Count | Should -Be 0   # not read again
        $stamp.SetValue($r, $stamp.GetValue($r).Replace("$((Get-Date).Date.Ticks)", "$((Get-Date).Date.AddDays(-1).Ticks)"))
        $r.Read($false).Last.Count | Should -Be 1
        Set-History @((New-Row $Now 'a'), (New-Row $Now 'b'))
        $r.Read($false).Last.Count | Should -Be 2
        Remove-Item -LiteralPath $History
        $r.Read($false).Last.Count | Should -Be 0
    }
    It 'keeps what it knew while the history cannot be read, and reads it next time' {
        Set-History (New-Row $Now 'a')
        $r = New-Reader
        [void]$r.Read($false)
        Set-History @((New-Row $Now 'a'), (New-Row $Now 'b'))
        $file = [IO.File]::Open($History, 'Open', 'ReadWrite', 'None')
        try { $r.Read($true).Last.Count | Should -Be 1 } finally { $file.Dispose() }
        $r.Read($false).Last.Count | Should -Be 2
        # Being written, by one that lets others read.
        Set-History (New-Row $Now 'c')
        $file = [IO.File]::Open($History, 'Open', 'ReadWrite', 'ReadWrite')
        try { $r.Read($false).Last[0].Step | Should -Be 'c' } finally { $file.Dispose() }
        # Between the old one and the new one (Write-FileSafely).
        Move-Item -LiteralPath $History "$History.tmp"
        $r.Read($false).Last.Count | Should -Be 1
    }
    It 'is not in the way of the run that writes the history' {
        Set-History (New-Row $Now 'a')
        $reading = [UpdateWindowsApp.StatusReader].Assembly.GetType('UpdateWindowsApp.Files').GetMethod('Open').Invoke($null, [object[]]@($History.ToString(), [Text.Encoding]::UTF8))
        try { { Write-FileSafely $History @('Run,Step', "$Now,b") } | Should -Not -Throw } finally { $reading.Dispose() }
        (New-Reader).Read($false).Last[0].Step | Should -Be 'b'
    }
    It 'how far a run is' {
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try {
            $r = New-Reader
            $r.Read($false).Progress | Should -BeNullOrEmpty
            Invoke-InRegion 'th-TH' { Set-RunProgress "a \ `"b`" $([char]0x3B1)" 5 26 }
            $s = $r.Read($true)
            "$($s.Running) $($s.Stopping) $($s.Progress.Number) $($s.Progress.Total)" | Should -Be 'True False 5 26'
            $s.Progress.Step | Should -BeExactly "a \ `"b`" $([char]0x3B1)"
            [math]::Abs(($s.Progress.StepStarted - (Get-Date)).TotalSeconds) | Should -BeLessThan 30
            [UpdateWindowsApp.Runs]::AskToStop()
            $r.Read($true).Stopping | Should -BeTrue
        } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        $s = $r.Read($true)
        "$($s.Running) $($s.Stopping) $($s.Progress)" | Should -Be 'False False '
    }
    It 'files that are broken, without an error: <_>' -ForEach '', ' ', '{', '{}', '[]', '[1', 'null', '{"Step"', '{"Step": "a"', '{"Step": "a\', '{"Step": "a\u12', '{"Step": "a", "Number": }', '{"Step": "a"} x', '{"Step": nothing}', '{"Score": 87, "Parts": [{"Of": 3', '<html>' {
        Set-State 'progress.json' $_; Set-State 'health.json' $_
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try { $s = (New-Reader).Read($true) } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        $s.Progress | Should -BeNullOrEmpty
        $s.Health | Should -BeNullOrEmpty
        [UpdateWindowsApp.Words]::Tooltip($s) | Should -Be 'Update Windows: a run is going on...'
    }
    It 'odd values, without an error' {
        Set-State 'progress.json' '{"step": "a\u0062\n", "Number": 1e99, "Total": null, "StepStarted": "soon"}'; Set-State 'health.json' ('[' * 100000)
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try { $s = (New-Reader).Read($true) } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        [UpdateWindowsApp.Words]::Progress($s.Progress, (Get-Date)) | Should -Be "step 0 of 0, ab`n (just started)"
        Set-State 'health.json' '{"Score": "high"}'
        (New-Reader).Read($false).Health | Should -BeNullOrEmpty
        Set-State 'health.json' ('{"Parts": ' + '[' * 100000)
        (New-Reader).Read($false).Health | Should -BeNullOrEmpty
    }
    It 'the newest report, the history page and the shortcut' {
        foreach ($n in '2026-11\a.html', '2026-12\b.html', '2026-12\c.html', '2026-12\d.txt') { New-Item -ItemType File -Force (Join-Path $LogRoot "Report\$n") | Out-Null }
        $day = 0
        foreach ($n in '2026-12\c.html', '2026-12\b.html', '2026-11\a.html', '2026-12\d.txt') { (Get-Item (Join-Path $LogRoot "Report\$n")).LastWriteTime = ([datetime]'2026-12-01').AddDays($day++) }
        $r = New-Reader
        $r.Read($true).Report | Should -Be (Get-LastReportPath $LogRoot)
        $r.Read($true).Report | Should -Be (Join-Path $LogRoot 'Report\2026-11\a.html')
        $r.Read($true).HistoryPage | Should -BeNullOrEmpty
        Set-Content (Join-Path $LogRoot 'History.html') 'x'; Set-Content (Join-Path $Root 'x.lnk') 'x'
        $r.Shortcut = Join-Path $Root 'x.lnk'
        $s = $r.Read($true)
        $s.HistoryPage | Should -Be (Join-Path $LogRoot 'History.html')
        $s.SignIn | Should -BeTrue
    }
    It 'asks for the schedule every 30 seconds at most' {
        $r = New-Reader
        [void]$r.Read($true)
        $on = Get-Private $r 'scheduleOn'; $at = Get-Private $r 'scheduleAt'
        $on.SetValue($r, $true)
        $r.Read($true).ScheduleOn | Should -BeTrue   # not asked again
        $at.SetValue($r, (Get-Date).AddSeconds(-31))
        $r.Read($true).ScheduleOn | Should -Be $false
    }
    It 'knows the date of a task that is there' {
        # One of Windows' own; it's only looked at.
        $task = Get-ScheduledTask | Where-Object { $_.State -eq 'Ready' -and $_.Triggers } | Where-Object { ($_ | Get-ScheduledTaskInfo).NextRunTime } | Select-Object -First 1
        if (-not $task) { Set-ItResult -Skipped -Because 'this PC has no task with a next run'; return }
        $r = New-Reader; $r.TaskName = "$($task.TaskPath)$($task.TaskName)"
        $s = $r.Read($true)
        $s.ScheduleOn | Should -BeTrue
        $s.NextRun | Should -BeGreaterThan (Get-Date).AddDays(-1)
    }
}

Describe 'The steps left out in the settings' {
    BeforeEach { Clear-Program }
    BeforeAll {
        function Test-Unchecked([string]$Shared, [string]$Own) {
            if ($Shared) { Set-Content (Join-Path $Root 'settings.psd1') $Shared -Encoding UTF8 }
            if ($Own) { Set-Content (Join-Path $Root 'settings.local.psd1') $Own -Encoding UTF8 }
            $s = Read-Settings (Join-Path $Root 'settings.psd1') (Join-Path $Root 'settings.local.psd1')
            $was = @(Get-UncheckedAreas @{ Backups = 'OK' } $s) -contains 'Security'
            Set-History (New-Row $Now 'Backups')
            $is = (New-Reader).Read($true).SecurityUnchecked
            $is | Should -Be $was
            $is
        }
        $all = "'Security status', 'Defender definitions', 'Defender scan', 'Certificates and passwords', 'Windows Update'"
    }
    It 'as Read-Settings does: <Own>' -ForEach @(
        @{ Own = "@{ DisabledSteps = @(ALL) }"; Off = $true }
        @{ Own = "@{ DisabledSteps = ALL }"; Off = $true }
        @{ Own = "@{ 'disabledsteps' = @(ALL); MinFreeSpaceGB = 5 }"; Off = $true }
        @{ Own = "@{`r`n  # DisabledSteps = @()`r`n  <# } #> DisabledSteps =`r`n   @(`r`n 'Security status', # it's one`r`n 'Def*'`r`n 'Cert*'; 'Windows Update'`r`n )`r`n}`r`n"; Off = $true }
        @{ Own = "@{ StepTimeouts = @{ 'winget apps' = 90; DisabledSteps = 1 }; DisabledSteps = @('*') }"; Off = $true }
        @{ Own = "@{ DisabledSteps = '*' }"; Off = $true }
        @{ Own = "@{ DisabledSteps = `"*e*`" }"; Off = $true }
        @{ Own = "@{ DisabledSteps = @('*u*', '[c-d]*') }"; Off = $true }
        @{ Own = "@{ DisabledSteps = @('*u*', '[!x-z]*') }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('?*[adesu]?*') }"; Off = $true }
        @{ Own = "@{ DisabledSteps = @('``*') }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('Security') }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('') }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @() }"; Off = $false }
        @{ Own = "@{ PushNotifyUrl = 'it''s } @( here'; DisabledSteps = @('*') }"; Off = $true }
        @{ Own = "@{ DisabledSteps = @('*', 5) }"; Off = $false }
        @{ Own = "@{ DisabledSteps = `$null }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*'"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*',) }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('a' '*') }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*) }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*'); MinFreeSpaceGB = lots }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*'); PushNotifyUrl = `"`$env:x`" }"; Off = $false }
        @{ Own = "@{ DisabledSteps = @('*'); PushNotifyUrl = (Get-Date) }"; Off = $false }
        @{ Own = 'DisabledSteps = *'; Off = $false }
        @{ Own = '}'; Off = $false }
    ) {
        Test-Unchecked '' $Own.Replace('ALL', $all) | Should -Be (-not $Off)
    }
    It 'yours counts, unless it cannot be read; and the file that comes with it can be' {
        Test-Unchecked "@{ DisabledSteps = @('*') }" "@{ DisabledSteps = @() }" | Should -BeTrue
        Test-Unchecked '' "@{ MinFreeSpaceGB = 5 }" | Should -BeFalse
        Test-Unchecked '' "@{ DisabledSteps = @(" | Should -BeFalse
        $real = [IO.File]::ReadAllText((Join-Path $RepoRoot 'settings.psd1'))
        Test-Unchecked $real '@{ }' | Should -BeTrue
        Test-Unchecked ($real -replace '(DisabledSteps\s+=) @\(\)', '$1 @(''*'')') '' | Should -BeFalse
    }
    It 'sees a change of the settings' {
        Set-History (New-Row $Now 'Backups')
        $r = New-Reader
        $r.Read($true).SecurityUnchecked | Should -BeTrue
        Set-Content (Join-Path $Root 'settings.local.psd1') "@{ DisabledSteps = @('*') }"
        $r.Read($true).SecurityUnchecked | Should -BeFalse
    }
}

Describe 'The picture of the icon' {
    BeforeAll {
        # At 16 pixels: # the colour, o the mark in it, . nothing.
        $shapes = @{
            green = @'
................
.....######.....
...##########...
..############..
..#############.
.##########o###.
.#########oo###.
.########oo####.
.###oo##ooo####.
.###oooooo#####.
.####oooo######.
.#####oo#######.
..############..
...##########...
....########....
.......##.......
'@
            yellow = @'
................
.......##.......
.......##.......
......####......
......####......
.....##oo##.....
.....##oo###....
....###oo###....
...####oo####...
...####oo####...
..############..
..#####oo#####..
.######oo######.
.##############.
.##############.
................
'@
            red = @'
................
..############..
.##############.
.##############.
.##############.
.###ooo##ooo###.
.####oooooo####.
.#####oooo#####.
.#####oooo#####.
.####oooooo####.
.####oo##ooo###.
.####o####o####.
.##############.
.##############.
..############..
................
'@
            blue = @'
................
......####...##.
....###########.
...####..######.
..###.....#####.
..##.....######.
.###........###.
.##.............
.##.............
.###.........##.
..##........###.
..###.......##..
...###....####..
...##########...
.....######.....
................
'@
            gray = @'
................
.....######.....
....#########...
...##......###..
..##........##..
.##..........##.
.##..........##.
.##..######...#.
.#...######...#.
.##...........#.
.##..........##.
..##.........##.
..###.......##..
...####...###...
.....#######....
................
'@
        }
        # A picture's pixels (blue, green, red, how solid).
        function Get-Pixels([Drawing.Bitmap]$Picture) {
            $all = $Picture.LockBits((New-Object Drawing.Rectangle 0, 0, $Picture.Width, $Picture.Height), 'ReadOnly', 'Format32bppArgb')
            $bytes = New-Object byte[] ($all.Stride * $Picture.Height)
            [Runtime.InteropServices.Marshal]::Copy($all.Scan0, $bytes, 0, $bytes.Length)
            $Picture.UnlockBits($all); $Picture.Dispose()
            , $bytes
        }
    }
    It 'is a <Color> of its own shape' -ForEach @(
        @{ Color = 'green'; Name = 'Good' }, @{ Color = 'yellow'; Name = 'Warning' }, @{ Color = 'red'; Name = 'Bad' }, @{ Color = 'blue'; Name = 'Accent' }, @{ Color = 'gray'; Name = 'Text2' }
    ) {
        foreach ($dark in $true, $false) {
            $of = { param($n) [Drawing.ColorTranslator]::FromHtml((Get-UiColor $n -Dark:$dark)) }
            $fill = & $of $Name; $mark = & $of 'OnAccent'
            $p = Get-Pixels ([UpdateWindowsApp.StatusIcon]::Draw($Color, 16, $dark))
            $rows = for ($y = 0; $y -lt 16; $y++) {
                -join $(for ($x = 0; $x -lt 16; $x++) {
                    $i = ($y * 16 + $x) * 4
                    $far = { param($c) [math]::Abs($p[$i] - $c.B) + [math]::Abs($p[$i + 1] - $c.G) + [math]::Abs($p[$i + 2] - $c.R) }
                    if ($p[$i + 3] -lt 128) { '.' } elseif ((& $far $fill) -le (& $far $mark)) { '#' } else { 'o' }
                })
            }
            $rows -join "`n" | Should -Be $shapes[$Color].Replace("`r", '')
        }
    }
    It 'is another one for each status, at each size, and the icon has the same pixels' {
        foreach ($size in 16, 20, 24, 32, 40, 48) {
            foreach ($dark in $true, $false) {
                $seen = foreach ($c in 'green', 'yellow', 'red', 'blue', 'gray') {
                    $want = [Convert]::ToBase64String((Get-Pixels ([UpdateWindowsApp.StatusIcon]::Draw($c, $size, $dark))))
                    $icon = [UpdateWindowsApp.StatusIcon]::Make($c, $size, $dark)
                    "$($icon.Width) $($icon.Height)" | Should -Be "$size $size"
                    [Convert]::ToBase64String((Get-Pixels $icon.ToBitmap())) | Should -Be $want
                    $icon.Dispose()
                    $want
                }
                @($seen | Select-Object -Unique).Count | Should -Be 5
            }
        }
    }
    It 'leaves no handles behind' {
        Add-Type -Namespace UpdateWindowsTest -Name Handles -MemberDefinition '[DllImport("user32.dll")] public static extern int GetGuiResources(IntPtr process, int what);'
        $count = { $me = [Diagnostics.Process]::GetCurrentProcess(); [UpdateWindowsTest.Handles]::GetGuiResources($me.Handle, 0) + [UpdateWindowsTest.Handles]::GetGuiResources($me.Handle, 1) }
        $make = { param($n) for ($i = 0; $i -lt $n; $i++) { [UpdateWindowsApp.StatusIcon]::Make('green', 16, $true).Dispose() } }
        & $make 5
        $before = & $count
        & $make 200
        (& $count) - $before | Should -BeLessThan 20
    }
}

# To delete together with lib\Tray.ps1.
Describe 'The same as lib\Tray.ps1' {
    BeforeEach { Clear-Program }
    BeforeAll { Mock Test-RunInProgress { [UpdateWindowsApp.Runs]::Going() } }
    It 'the colour and the tooltip, from any history (<_>)' -ForEach 'en-US', 'el-GR', 'fi-FI', 'th-TH', 'ar-SA' {
        Invoke-InRegion $_ {
            foreach ($name in $Histories.Keys) {
                Remove-Item -LiteralPath $History -ErrorAction SilentlyContinue
                if ($null -ne $Histories[$name]) { Set-HistoryText $Histories[$name] }
                foreach ($health in $null, 0, 100) {
                    if ($null -eq $health) { Remove-Item (Join-Path $LogRoot 'state\health.json') -ErrorAction SilentlyContinue } else { Save-HealthScore @{ Score = $health; Parts = @() } }
                    $s = (New-Reader).Read($false); $d = Get-TrayData @{}
                    $want = Get-TrayStatus $d.Last $d.Running $d.Progress $d.Health
                    "$([UpdateWindowsApp.Words]::Color($s)) $([UpdateWindowsApp.Words]::Tooltip($s))" | Should -BeExactly "$($want.Color) $($want.Text)" -Because $name
                }
            }
        }
    }
    It 'the tooltip of a run' {
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try {
            foreach ($step in 'winget apps', ('x' * 26), ('x' * 27), "$('x' * 22) $('y' * 9)", '') {
                Set-RunProgress $step 7 41
                $s = (New-Reader).Read($true); $d = Get-TrayData @{}
                $want = Get-TrayStatus $d.Last $d.Running $d.Progress $d.Health
                "$([UpdateWindowsApp.Words]::Color($s)) $([UpdateWindowsApp.Words]::Tooltip($s))" | Should -BeExactly "$($want.Color) $($want.Text)"
            }
        } finally { $lock.ReleaseMutex(); $lock.Dispose() }
    }
    It 'what the panel shows' {
        Mock Get-TraySchedule { @{ On = $false; Next = $null } }
        Mock Get-ShortcutPaths { @{ Tray = Join-Path $TestTemp 'none.lnk'; Desktop = Join-Path $TestTemp 'none.lnk' } }
        Set-History @((New-Row $Now 'a' 'FAILED (x)' 'n'), (New-Row $Now 'b' 'OK (warnings)'))
        New-Item -ItemType File -Force (Join-Path $LogRoot 'Report\2026-12\a.html') | Out-Null
        $s = (New-Reader).Read($true); $d = Get-TrayData @{} -Panel
        "$($s.Running) $($s.Stopping) $($s.LastResult) $($s.Problems.Count) $([bool]$s.Report) $([bool]$s.HistoryPage) $($s.Admin) $($s.SignIn) $($s.ScheduleOn)" |
            Should -Be "$($d.Running) $($d.Stopping) $($d.Dashboard.LastResult) $(@($d.Dashboard.Problems).Count) $($d.Report) $($d.HistoryPage) $($d.Admin) $($d.SignIn) $($d.Schedule.On)"
    }
    It 'the schedule' {
        foreach ($name in "No such task $PID", '\Microsoft\Windows\Defrag\ScheduledDefrag', '\Microsoft\Windows\Registry\RegIdleBackup') {
            $r = New-Reader; $r.TaskName = $name
            $s = $r.Read($true); $want = Get-TraySchedule $name
            "$($s.ScheduleOn) $($s.NextRun)" | Should -Be "$($want.On) $($want.Next)"
        }
    }
    It 'the icon, pixel for pixel, at <_>' -ForEach 16, 20, 24, 32, 40, 48 {
        foreach ($c in 'green', 'yellow', 'red', 'blue', 'gray') {
            foreach ($dark in $true, $false) {
                $mine = [UpdateWindowsApp.StatusIcon]::Make($c, $_, $dark); $theirs = New-StatusIcon $c $_ -Dark:$dark
                $pixels = foreach ($p in [UpdateWindowsApp.StatusIcon]::Draw($c, $_, $dark), (New-StatusImage $c $_ -Dark:$dark), $mine.ToBitmap(), $theirs.ToBitmap()) {
                    $m = New-Object IO.MemoryStream; $p.Save($m, [Drawing.Imaging.ImageFormat]::Png); $p.Dispose(); [Convert]::ToBase64String($m.ToArray())
                }
                $mine.Dispose(); $theirs.Dispose()
                @($pixels | Select-Object -Unique).Count | Should -Be 1 -Because "$c $dark"
            }
        }
    }
}
