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
