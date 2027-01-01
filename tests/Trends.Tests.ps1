# Free space history and its warnings, and the History.html charts (lib\Trends.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    $Now = [datetime]'2026-06-30 03:00'
    # Rows like disk-space.csv holds for one drive: one per day, the last from yesterday.
    function New-Rows([double[]]$FreeGB, [string]$Drive = 'C:') {
        $n = $FreeGB.Count
        for ($i = 0; $i -lt $n; $i++) {
            [pscustomobject]@{ Run = $Now.AddDays($i - $n).ToString('yyyy-MM-dd HH:mm'); Drive = $Drive; Label = ''; FreeGB = "$($FreeGB[$i])"; SizeGB = '500' }
        }
    }
    function New-Drive([double]$FreeGB, [string]$Drive = 'C:', [string]$Label = '') { @{ Drive = $Drive; Label = $Label; FreeGB = $FreeGB; SizeGB = 500 } }
    function Get-TestSettings { $s = Get-DefaultSettings; $s.MinFreeSpaceGB = 10; $s.DiskDropWarnGB = 5; $s.DiskForecastDays = 30; $s }
    $env:SystemDrive | Should -Be 'C:'   # the messages below assume it
}
AfterAll { Remove-TestFolder }

Describe 'Free space warnings' {
    It 'says nothing on the first run' {
        @(Get-DiskTrendWarnings @() (New-Drive 50) (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'says nothing when free space is steady' {
        @(Get-DiskTrendWarnings (New-Rows 50, 50.2, 49.9, 50, 50.1, 50, 49.8) (New-Drive 50) (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'warns about a drop since the last run' {
        $w = @(Get-DiskTrendWarnings (New-Rows 80, 80) (New-Drive 72) (Get-TestSettings) $Now)
        $w.Count | Should -Be 1
        $w[0] | Should -BeLike 'C: has 8 GB less free space than at the last run*80 -> 72 GB*'
    }
    It 'does not warn about a drop smaller than DiskDropWarnGB, or when it is 0' {
        @(Get-DiskTrendWarnings (New-Rows 80, 80) (New-Drive 76) (Get-TestSettings) $Now).Count | Should -Be 0
        $s = Get-TestSettings; $s.DiskDropWarnGB = 0
        @(Get-DiskTrendWarnings (New-Rows 80, 80) (New-Drive 60) $s $Now).Count | Should -Be 0
    }
    It 'compares each drive with its own rows' {
        $rows = @(New-Rows 80, 80 'C:') + @(New-Rows 300, 300 'D:')
        @(Get-DiskTrendWarnings $rows (New-Drive 80 'D:' 'Data') (Get-TestSettings) $Now)[0] | Should -BeLike 'D: (Data) has 220 GB less*'
        @(Get-DiskTrendWarnings $rows (New-Drive 300 'D:') (Get-TestSettings) $Now).Count | Should -Be 0
        @(Get-DiskTrendWarnings $rows (New-Drive 50 'E:') (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'warns when the drive is heading for MinFreeSpaceGB within DiskForecastDays' {
        # 1 GB a day, 20 GB free: below 10 GB in about 10 days.
        $w = @(Get-DiskTrendWarnings (New-Rows 30, 29, 28, 27, 26, 25, 24, 23, 22, 21) (New-Drive 20) (Get-TestSettings) $Now)
        $w.Count | Should -Be 1
        $w[0] | Should -BeLike '*filling up by about 1 GB a day*- when update runs are cancelled - in about 10 days*'
    }
    It 'only mentions cancelled runs for the Windows drive' {
        $w = @(Get-DiskTrendWarnings (New-Rows 30, 29, 28, 27, 26, 25, 24, 23, 22, 21 'D:') (New-Drive 20 'D:') (Get-TestSettings) $Now)
        $w[0] | Should -BeLike 'D: is filling up*less than 10 GB free in about 10 days.'
    }
    It 'does not forecast when it would take longer than DiskForecastDays' {
        # 1 GB a day, 60 GB free: 50 days.
        @(Get-DiskTrendWarnings (New-Rows 70, 69, 68, 67, 66, 65, 64, 63, 62, 61) (New-Drive 60) (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'does not forecast from too few runs or too short a time' {
        @(Get-DiskTrendWarnings (New-Rows 25, 22) (New-Drive 20) (Get-TestSettings) $Now).Count | Should -Be 0
        @(Get-DiskTrendWarnings (New-Rows 23, 22, 21) (New-Drive 20) (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'ignores rows older than 30 days for the forecast' {
        $old = New-Rows 90, 80, 70, 60, 50, 40 | ForEach-Object { $_.Run = ([datetime]$_.Run).AddDays(-60).ToString('yyyy-MM-dd HH:mm'); $_ }
        @(Get-DiskTrendWarnings (@($old) + @(New-Rows 30, 30, 30, 30, 30, 30)) (New-Drive 30) (Get-TestSettings) $Now).Count | Should -Be 0
    }
    It 'skips rows without a number' {
        $rows = @(New-Rows 50, 50) + [pscustomobject]@{ Run = $Now.AddHours(-1).ToString('yyyy-MM-dd HH:mm'); Drive = 'C:'; Label = ''; FreeGB = ''; SizeGB = '' }
        @(Get-DiskTrendWarnings $rows (New-Drive 49) (Get-TestSettings) $Now).Count | Should -Be 0
    }
}

Describe 'disk-space.csv' {
    BeforeEach { Remove-Item -LiteralPath (Get-DiskSpacePath) -Force -ErrorAction SilentlyContinue }
    It 'keeps one row per drive per run' {
        Add-DiskSpaceRows @((New-Drive 50.5), (New-Drive 200 'D:' 'Data'))
        Add-DiskSpaceRows @((New-Drive 49.5), (New-Drive 199 'D:' 'Data'))
        $rows = @(Get-DiskSpaceRows)
        $rows.Count | Should -Be 4
        $rows[2].FreeGB | Should -Be '49.5'
        $rows[3].Drive | Should -Be 'D:'
        $rows[3].Label | Should -Be 'Data'
        $rows[3].Run | Should -Be $Run.Started.ToString('yyyy-MM-dd HH:mm')
    }
    It 'writes numbers with a dot whatever the language of Windows' {
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = 'el-GR'
            Add-DiskSpaceRows @(New-Drive 50.5)
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
        (Get-DiskSpaceRows)[0].FreeGB | Should -Be '50.5'
    }
    It 'drops rows older than two years' {
        $old = [pscustomobject]@{ Run = (Get-Date).AddYears(-3).ToString('yyyy-MM-dd HH:mm'); Drive = 'C:'; Label = ''; FreeGB = '1'; SizeGB = '500' }
        New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
        $old | Export-Csv -LiteralPath (Get-DiskSpacePath) -NoTypeInformation -Encoding UTF8
        Add-DiskSpaceRows @(New-Drive 50)
        @(Get-DiskSpaceRows).Count | Should -Be 1
    }
    It 'takes the newest status of a step, in whatever order the rows are' {
        $day = { param($Ago) (Get-Date).AddDays(-$Ago).ToString('yyyy-MM-dd') + ' 03:00' }
        $rows = @(
            [pscustomobject]@{ Run = & $day 1; Step = 'npm'; Status = 'OK'; Note = 'new' }
            [pscustomobject]@{ Run = & $day 9; Step = 'NPM'; Status = 'FAILED (x)'; Note = 'old' }
            [pscustomobject]@{ Run = & $day 40; Step = 'pip'; Status = 'OK'; Note = '' }
            [pscustomobject]@{ Run = & $day 1; Step = 'WSL'; Status = 'FAILED (x)'; Note = 'first' }
            [pscustomobject]@{ Run = & $day 1; Step = 'WSL'; Status = 'OK (warnings)'; Note = 'second' })
        $l = Get-LatestStatuses $rows
        $l.Count | Should -Be 2
        $l['npm'] | Should -Be 'OK'
        $l['WSL'] | Should -Be 'OK (warnings)'
        (Get-NewestStepRows $rows)['WSL'].Note | Should -Be 'second'
        @(Get-LastRunRows $rows).Note | Should -Be @('new', 'first', 'second')
        (Get-NewestStepRows @()).Count | Should -Be 0
        @(Get-LastRunRows @()).Count | Should -Be 0
    }
    It 'Get-DiskSpace measures every fixed drive, the Windows drive first' {
        $drives = @(Get-DiskSpace)
        $drives[0].Drive | Should -Be $env:SystemDrive
        foreach ($d in $drives) {
            $d.SizeGB | Should -BeGreaterThan 0
            $d.FreeGB | Should -BeLessOrEqual $d.SizeGB
        }
    }
    It 'names a drive by its label' {
        Get-DriveTitle (New-Drive 1 'D:' 'Data') | Should -Be 'D: (Data)'
        Get-DriveTitle (New-Drive 1 'C:') | Should -Be 'C:'
    }
}

Describe 'Charts' {
    It 'waits for two points' {
        ConvertTo-SvgChart @([pscustomobject]@{ Date = $Now; Value = 5 }) 'GB' | Should -BeLike '*appears after a few runs*'
    }
    It 'draws a line through the points, with tooltips and the limit line' {
        $pts = 1..3 | ForEach-Object { [pscustomobject]@{ Date = $Now.AddDays($_); Value = 10 * $_ } }
        $svg = ConvertTo-SvgChart $pts 'GB' 10 'runs are cancelled below 10 GB'
        $svg | Should -BeLike '<svg*</svg>'
        $svg | Should -BeLike '*<polyline points="*'
        ([regex]::Matches($svg, '<circle')).Count | Should -Be 3
        $svg | Should -BeLike '*<title>2026-07-03 03:00: 30 GB</title>*'
        $svg | Should -BeLike '*class="limit"*runs are cancelled below 10 GB*'
    }
    It 'writes numbers with a dot whatever the language of Windows' {
        $culture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = 'el-GR'
            $pts = 1..2 | ForEach-Object { [pscustomobject]@{ Date = $Now.AddHours($_ * 7); Value = 3.3 * $_ } }
            $points = [regex]::Match((ConvertTo-SvgChart $pts 'GB'), 'points="([^"]+)"').Groups[1].Value
            $points | Should -Match '^[\d.]+,[\d.]+ [\d.]+,[\d.]+$'
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $culture }
    }
}

Describe 'Where the space went' {
    It 'a drop names the folders on that drive that grew most' {
        $grown = @(@{ Path = 'D:\Videos'; GB = 11 }, @{ Path = 'C:\Temp'; GB = 2 }, @{ Path = 'D:\Games\X'; GB = 1.5 })
        $w = @(Get-DiskTrendWarnings (New-Rows 80, 80 'D:') (New-Drive 66 'D:' 'Data') (Get-TestSettings) $Now $grown)
        $w[0] | Should -BeLike '*80 -> 66 GB. Grew most: D:\Videos +11 GB, D:\Games\X +1.5 GB.'
    }
    It 'reads the folders the step found during this run only' {
        $path = Join-Path $Run.LogRoot 'state\folder-growth.json'
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        @{ Run = $Run.Started.AddMinutes(5).ToString('s'); Grown = @(@{ Path = 'C:\A'; GB = 2 }) } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $path
        @(Get-FolderGrowth)[0].Path | Should -Be 'C:\A'
        @{ Run = $Run.Started.AddDays(-1).ToString('s'); Grown = @(@{ Path = 'C:\A'; GB = 2 }) } | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath $path
        @(Get-FolderGrowth).Count | Should -Be 0
    }
}

Describe 'trends.csv' {
    BeforeEach { Remove-Item -LiteralPath (Get-TrendsPath) -Force -ErrorAction SilentlyContinue }
    It 'keeps one row per measure and item' {
        Add-TrendRows @([pscustomobject]@{ Measure = 'Drive wear %'; Item = 'SSD'; Value = '3' }, [pscustomobject]@{ Measure = 'Apps updated'; Item = ''; Value = 4 })
        $rows = @(Get-TrendRows)
        $rows.Count | Should -Be 2
        $rows[0].Run | Should -Be $Run.Started.ToString('yyyy-MM-dd HH:mm')
        $rows[1].Value | Should -Be '4'
    }
    It 'takes the list update.ps1 keeps ($Run.Trends)' {
        $list = New-Object 'System.Collections.Generic.List[object]'
        $list.Add([pscustomobject]@{ Measure = 'Apps updated'; Item = ''; Value = 0 })
        Add-TrendRows $list
        @(Get-TrendRows).Count | Should -Be 1
        @(Get-TrendWarnings @() $list).Count | Should -Be 0
    }
    It 'warns about a drive wearing fast' {
        $rows = @(0..3 | ForEach-Object { [pscustomobject]@{ Run = $Now.AddDays(-20 + $_).ToString('yyyy-MM-dd HH:mm'); Measure = 'Drive wear %'; Item = 'SSD'; Value = '3' } })
        @(Get-TrendWarnings $rows @([pscustomobject]@{ Measure = 'Drive wear %'; Item = 'SSD'; Value = '9' }) $Now)[0] | Should -BeLike 'SSD wore 6% in the last 30 days (now 9% worn)*'
        @(Get-TrendWarnings $rows @([pscustomobject]@{ Measure = 'Drive wear %'; Item = 'SSD'; Value = '4' }) $Now).Count | Should -Be 0
        $battery = @([pscustomobject]@{ Run = $Now.AddDays(-60).ToString('yyyy-MM-dd HH:mm'); Measure = 'Battery capacity %'; Item = 'Battery'; Value = '90' })
        @(Get-TrendWarnings $battery @([pscustomobject]@{ Measure = 'Battery capacity %'; Item = 'Battery'; Value = '84' }) $Now)[0] | Should -BeLike 'The battery lost 6% of its capacity in the last 90 days (now 84%)*'
        @(Get-TrendWarnings $battery @([pscustomobject]@{ Measure = 'Battery capacity %'; Item = 'Battery'; Value = '88' }) $Now).Count | Should -Be 0
        @(Get-TrendWarnings $rows @([pscustomobject]@{ Measure = 'Drive wear %'; Item = 'Other'; Value = '50' }) $Now).Count | Should -Be 0
    }
    It 'adds up counts per week' {
        $pts = @(
            [pscustomobject]@{ Date = [datetime]'2026-11-30 03:00'; Value = 2; Series = 'App crashes' }   # Monday
            [pscustomobject]@{ Date = [datetime]'2026-12-06 03:00'; Value = 3; Series = 'App crashes' }   # Sunday, same week
            [pscustomobject]@{ Date = [datetime]'2026-12-07 03:00'; Value = 1; Series = 'App crashes' }   # next Monday
            [pscustomobject]@{ Date = [datetime]'2026-12-01 03:00'; Value = 1; Series = 'Blue screens' }
        )
        $w = @(ConvertTo-WeeklyPoints $pts | Sort-Object Series, Date)
        $w.Count | Should -Be 3
        $w[0].Value | Should -Be 5
        $w[0].Date | Should -Be ([datetime]'2026-11-30')
        $w[0].Label | Should -Be 'week of 2026-11-30'
        $w[2].Series | Should -Be 'Blue screens'
    }
}

Describe 'Run time by step' {
    It 'adds up the biggest steps per run, the rest as Other' {
        $rows = @(
            foreach ($run in '2026-12-01 03:00', '2026-12-02 03:00') {
                [pscustomobject]@{ Run = $run; Step = 'Windows Update'; Minutes = '10' }
                [pscustomobject]@{ Run = $run; Step = 'winget apps'; Minutes = '4' }
                [pscustomobject]@{ Run = $run; Step = 'npm'; Minutes = '0.5' }
                [pscustomobject]@{ Run = $run; Step = 'pip'; Minutes = '0.3' }
            })
        $d = Get-RunTimeByStep $rows 30 2
        $d.Steps | Should -Be @('Windows Update', 'winget apps', 'Other')
        $d.Runs.Count | Should -Be 2
        $d.Runs[0].Parts['Other'] | Should -Be 0.8
        $d.Runs[1].Parts['Windows Update'] | Should -Be 10
        $svg = ConvertTo-SvgStackedBars $d
        ([regex]::Matches($svg, '<rect ')).Count | Should -Be 6   # 3 parts in each of 2 bars
        ([regex]::Matches($svg, '<span><i class=')).Count | Should -Be 3   # the legend
        $svg | Should -Match 'Windows Update: 10 min'
        ConvertTo-SvgStackedBars (Get-RunTimeByStep @($rows[0])) | Should -BeLike '*after a few runs*'
    }
}

Describe 'Health score' {
    BeforeAll {
        $s = Get-DefaultSettings
        $roomy = @(@{ Drive = $env:SystemDrive; FreeGB = 200; SizeGB = 500 })
    }
    It 'is 100 when every check passed and there is room' {
        $st = @{ 'Security status' = 'OK'; 'Disk and battery health' = 'OK'; 'Windows status' = 'OK'; 'Backups' = 'OK' }
        (Get-HealthScore $st $roomy $s).Score | Should -Be 100
    }
    It 'takes off half for warnings and leaves out what is not known' {
        $st = @{ 'Security status' = 'OK (warnings)'; 'Defender definitions' = 'OK'; 'Backups' = 'FAILED (x)' }
        $h = Get-HealthScore $st $roomy $s
        @($h.Parts.Name) | Should -Be @('Security', 'Space')
        $h.Parts[0].Points | Should -Be 15   # half: its main check
        $h.Parts[0].Why | Should -Be 'warnings from Security status'
        $h.Score | Should -Be 70             # 35 of 50
        (Get-HealthScore @{ 'Security status' = 'OK'; 'Defender definitions' = 'OK (warnings)' } $roomy $s).Parts[0].Points | Should -Be 22   # 30 * 0.75, rounded to even
        Format-HealthScore $h | Should -Be 'Health 70/100 - Security 15/30 (warnings from Security status), Space 20/20'
    }
    It 'counts the free space on the Windows drive' {
        $st = @{ 'Backups' = 'OK' }
        (Get-HealthScore $st @(@{ Drive = $env:SystemDrive; FreeGB = 50; SizeGB = 400 }) $s).Parts[1].Points | Should -Be 10   # 12.5% free
        (Get-HealthScore $st @(@{ Drive = $env:SystemDrive; FreeGB = 400; SizeGB = 4000 }) $s).Parts[1].Points | Should -Be 20  # 10%, and plenty
        (Get-HealthScore $st @(@{ Drive = $env:SystemDrive; FreeGB = 55; SizeGB = 4000 }) $s).Parts[1].Points | Should -Be 10
        (Get-HealthScore $st @(@{ Drive = $env:SystemDrive; FreeGB = 5; SizeGB = 40 }) $s).Parts[1].Points | Should -Be 0     # under MinFreeSpaceGB
        Get-HealthScore @{} @() $s | Should -BeNullOrEmpty
    }
    It "uses each step's newest result, this run's first" {
        $rows = @([pscustomobject]@{ Run = (Get-Date).AddDays(-2).ToString('yyyy-MM-dd HH:mm'); Step = 'Backups'; Status = 'OK (warnings)' }
                  [pscustomobject]@{ Run = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); Step = 'Backups'; Status = 'OK' }
                  [pscustomobject]@{ Run = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm'); Step = 'npm'; Status = 'OK' }
                  [pscustomobject]@{ Run = '2020-01-01 03:00'; Step = 'Old'; Status = 'OK' })
        $l = Get-LatestStatuses $rows @{ npm = 'FAILED (x)' }
        $l['Backups'] | Should -Be 'OK'
        $l['npm'] | Should -Be 'FAILED (x)'
        $l.ContainsKey('Old') | Should -BeFalse
    }
    It 'is saved for the tray and the dashboard' {
        $root = Join-Path $TestTemp 'health-logs'
        Save-HealthScore @{ Score = 77; Parts = @([pscustomobject]@{ Name = 'Space'; Points = 10; Of = 20; Why = 'x' }) } $root
        $saved = Get-SavedHealthScore $root
        $saved.Score | Should -Be 77
        $saved.Parts[0].Name | Should -Be 'Space'
        Get-SavedHealthScore (Join-Path $TestTemp 'nowhere') | Should -BeNullOrEmpty
    }
}

Describe 'Charts with several lines' {
    It 'draws a line and a legend entry per series' {
        $pts = foreach ($s in 'SSD A', 'SSD B') { 1..3 | ForEach-Object { [pscustomobject]@{ Date = $Now.AddDays($_); Value = $_; Series = $s } } }
        $svg = ConvertTo-SvgChart $pts '%'
        ([regex]::Matches($svg, '<polyline')).Count | Should -Be 2
        $svg | Should -Match 'class="series c0"'
        $svg | Should -Match 'class="series c1"'
        $svg | Should -Match '>SSD B</span>'
        $svg | Should -Match '<title>SSD A - 2026-07-01 03:00: 1 %</title>'
    }
    It 'uses a label in place of the date' {
        $pts = 1..2 | ForEach-Object { [pscustomobject]@{ Date = $Now.AddDays(7 * $_); Value = 1; Label = "week $_" } }
        ConvertTo-SvgChart $pts 'apps' | Should -Match '<title>week 1: 1 apps</title>'
    }
}

Describe 'Health score drops' {
    BeforeAll {
        $before = [pscustomobject]@{ When = '2026-12-03 03:00'; Score = 93; Parts = @(
            [pscustomobject]@{ Name = 'Backups'; Points = 15; Of = 15; Why = '' }, [pscustomobject]@{ Name = 'Security'; Points = 30; Of = 30; Why = '' }) }
    }
    It 'says how far it fell and what took the points' {
        $now = @{ Score = 80; Parts = @([pscustomobject]@{ Name = 'Backups'; Points = 2; Of = 15; Why = 'no backups found' }, [pscustomobject]@{ Name = 'Security'; Points = 30; Of = 30; Why = '' }) }
        $d = Get-HealthDrop $before $now 10
        $d.From | Should -Be 93
        $d.To | Should -Be 80
        @($d.Lost) | Should -Be @('Backups 15 -> 2 (no backups found)')
        $d.Text | Should -Be 'Health score down 13 points: 93 -> 80 since 2026-12-03 03:00. Backups 15 -> 2 (no backups found).'
    }
    It 'stays quiet for a small drop, a rise, no earlier score, or when turned off' {
        Get-HealthDrop $before @{ Score = 85; Parts = @() } 10 | Should -BeNullOrEmpty
        Get-HealthDrop $before @{ Score = 99; Parts = @() } 10 | Should -BeNullOrEmpty
        Get-HealthDrop $null @{ Score = 10; Parts = @() } 10 | Should -BeNullOrEmpty
        Get-HealthDrop $before @{ Score = 10; Parts = @() } 0 | Should -BeNullOrEmpty
    }
}
