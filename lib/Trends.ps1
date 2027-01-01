# Trends across runs, charted in History.html: update-logs\disk-space.csv (free space on each
# drive, one row per drive per run) and update-logs\trends.csv (other measurements, below).

function Get-DiskSpacePath { Join-Path $Run.LogRoot 'disk-space.csv' }

function Get-DiskSpaceRows {
    $path = Get-DiskSpacePath
    if (Test-Path -LiteralPath $path) { @(Repair-RunRows @(Import-Csv -LiteralPath $path)) } else { @() }
}

# The earlier rows of a drive ($Drive: Drive, SizeGB): not those of another disk that had its letter (an external one).
function Select-DriveRows($Rows, $Drive) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $size = [Convert]::ToDouble($Drive.SizeGB, $inv)
    @($Rows | Where-Object {
        $was = 0.0
        $_.Drive -eq $Drive.Drive -and (-not $size -or -not [double]::TryParse([Convert]::ToString($_.SizeGB, $inv), 'Float', $inv, [ref]$was) -or -not $was -or [math]::Abs($was - $size) -le $size * 0.02)
    })
}

# A drive's name for messages and charts: "C:", or "D: (Data)" when it has a label.
function Get-DriveTitle($Drive) { if ($Drive.Label) { "$($Drive.Drive) ($($Drive.Label))" } else { "$($Drive.Drive)" } }

# Appends this run's free space ($Drives, from Get-DiskSpace) and drops rows older than two years.
function Add-DiskSpaceRows($Drives) {
    $when = Format-RunTime $Run.Started
    $inv = [Globalization.CultureInfo]::InvariantCulture   # numbers with a dot whatever the language of Windows
    $keepFrom = Format-RunTime (Get-Date).AddYears(-2) 'yyyy-MM-dd'
    $rows = @(Read-RunRowsToKeep (Get-DiskSpacePath) $keepFrom)
    foreach ($d in $Drives) {
        $rows += [pscustomobject][ordered]@{
            Run = $when; Drive = $d.Drive; Label = $d.Label
            FreeGB = ([double]$d.FreeGB).ToString($inv); SizeGB = ([double]$d.SizeGB).ToString($inv)
        }
    }
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    if ($rows.Count) { Write-FileSafely (Get-DiskSpacePath) @($rows | ConvertTo-Csv -NoTypeInformation) }
}

# Free space and size of each local fixed drive, in GB, the Windows drive first:
# @{ Drive = 'C:'; Label; FreeGB; SizeGB }. (Not from Win32_LogicalDisk, which says the same but takes 10 times as
# long the first time: a window waits for it.)
function Get-DiskSpace {
    $drives = @(foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -ne 'Fixed') { continue }
        # One that's locked, not formatted or just taken out can't say.
        try { if ($d.IsReady -and $d.TotalSize -gt 0) { @{ Drive = $d.Name.TrimEnd('\'); Label = "$($d.VolumeLabel)"; FreeGB = [math]::Round($d.TotalFreeSpace / 1GB, 1); SizeGB = [math]::Round($d.TotalSize / 1GB, 1) } } } catch { }
    })
    foreach ($d in $drives) { if ($d.Drive -eq $env:SystemDrive) { $d } }
    foreach ($d in $drives) { if ($d.Drive -ne $env:SystemDrive) { $d } }
}

# Least-squares slope of Y over X (X in days): how much Y changes per day.
function Get-Slope([double[]]$X, [double[]]$Y) {
    $n = $X.Count
    if ($n -lt 2) { return 0 }
    $mx = ($X | Measure-Object -Average).Average; $my = ($Y | Measure-Object -Average).Average
    $num = 0; $den = 0
    for ($i = 0; $i -lt $n; $i++) { $num += ($X[$i] - $mx) * ($Y[$i] - $my); $den += ($X[$i] - $mx) * ($X[$i] - $mx) }
    if ($den -eq 0) { 0 } else { $num / $den }
}

# Warnings about one drive ($Drive, from Get-DiskSpace), from earlier runs' rows and its free space now:
# - it dropped by DiskDropWarnGB or more since the last run (naming the folders that grew, from
#   $Grown: @{ Path; GB } from the "Disk space report" step);
# - at the rate of the last 30 days it will be below MinFreeSpaceGB within DiskForecastDays (on the
#   Windows drive, that's when update runs are cancelled).
function Get-DiskTrendWarnings($Rows, $Drive, [hashtable]$Settings, [datetime]$Now = (Get-Date), $Grown = @()) {
    $name = Get-DriveTitle $Drive
    $freeGB = [double]$Drive.FreeGB
    $mine = @(Select-DriveRows $Rows $Drive | Where-Object { "$($_.FreeGB)" -match '^\d+(\.\d+)?$' } | Sort-Object Run)
    if (-not $mine.Count) { return }

    $last = $mine[-1]
    $drop = [double]$last.FreeGB - $freeGB
    if ($Settings.DiskDropWarnGB -gt 0 -and $drop -ge $Settings.DiskDropWarnGB) {
        $where = @($Grown | Where-Object { "$($_.Path)" -like "$($Drive.Drive)\*" } | Sort-Object { [double]$_.GB } -Descending | Select-Object -First 3)
        $why = if ($where.Count) { " Grew most: $(($where | ForEach-Object { "$($_.Path) +$($_.GB) GB" }) -join ', ')." } else { '' }
        "$name has $([math]::Round($drop, 1)) GB less free space than at the last run ($($last.Run)): $($last.FreeGB) -> $freeGB GB.$why"
    }

    $min = $Settings.MinFreeSpaceGB
    if ($Settings.DiskForecastDays -gt 0 -and $freeGB -gt $min) {
        $from = $Now.AddDays(-30)
        $recent = @($mine | Where-Object { [datetime]$_.Run -ge $from })
        if ($recent.Count -ge 3) {
            $x = @($recent | ForEach-Object { ([datetime]$_.Run - $from).TotalDays }) + ($Now - $from).TotalDays
            $y = @($recent | ForEach-Object { [double]$_.FreeGB }) + $freeGB
            $span = $x[-1] - $x[0]
            $perDay = Get-Slope $x $y
            if ($span -ge 5 -and $perDay -lt -0.05) {
                $days = [math]::Floor(($freeGB - $min) / -$perDay)
                if ($days -le $Settings.DiskForecastDays) {
                    $why = if ($Drive.Drive -eq $env:SystemDrive) { ' - when update runs are cancelled -' } else { '' }
                    "$name is filling up by about $([math]::Round(-$perDay, 1)) GB a day (last $([math]::Round($span)) days). " +
                    "At that rate it will have less than $min GB free$why in about $days days."
                }
            }
        }
    }
}

# Folders that grew, as the "Disk space report" step saved them during this run (none if it didn't run).
function Get-FolderGrowth {
    $path = Join-Path $Run.LogRoot 'state\folder-growth.json'
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    $saved = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if (-not $saved.Run -or [datetime]$saved.Run -lt $Run.Started) { return @() }
    @($saved.Grown)
}

# ----- trends.csv: other measurements, one row per measure, item and run -----
# Steps record them with Set-StepTrend (lib\StepHelpers.ps1): drive wear and temperature, battery
# capacity, startup time, crashes; update.ps1 adds how many apps each run updated and how long it took.

function Get-TrendsPath { Join-Path $Run.LogRoot 'trends.csv' }

function Get-TrendRows {
    $path = Get-TrendsPath
    if (Test-Path -LiteralPath $path) { @(Repair-RunRows @(Import-Csv -LiteralPath $path)) } else { @() }
}

# Appends this run's measurements ($Values: objects with Measure, Item, Value) and drops rows older
# than two years.
function Add-TrendRows($Values) {
    $when = Format-RunTime $Run.Started
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $keepFrom = Format-RunTime (Get-Date).AddYears(-2) 'yyyy-MM-dd'
    $rows = @(Read-RunRowsToKeep (Get-TrendsPath) $keepFrom)
    # No @() around $Values: on a List (as $Run.Trends is) Windows PowerShell fails with "Argument
    # types do not match".
    foreach ($v in $Values) {
        $rows += [pscustomobject][ordered]@{ Run = $when; Measure = $v.Measure; Item = $v.Item; Value = ([double]$v.Value).ToString($inv) }
    }
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    if ($rows.Count) { Write-FileSafely (Get-TrendsPath) @($rows | ConvertTo-Csv -NoTypeInformation) }
}

# Warnings from this run's measurements ($Values) against earlier rows: a drive that wore 5% or
# more in the last 30 days (SSDs usually wear about 1% in months), a battery that lost 5% or more
# of its capacity in the last 90 days (they usually lose that in about a year).
function Get-TrendWarnings($Rows, $Values, [datetime]$Now = (Get-Date)) {
    $from90 = Format-RunTime $Now.AddDays(-90)
    foreach ($v in @($Values | Where-Object Measure -eq 'Battery capacity %')) {
        $earlier = @($Rows | Where-Object { $_.Measure -eq $v.Measure -and $_.Item -eq $v.Item -and $_.Run -ge $from90 } | ForEach-Object { [double]$_.Value })
        if (-not $earlier.Count) { continue }
        $high = ($earlier | Measure-Object -Maximum).Maximum
        if ($high - [double]$v.Value -ge 5) { "The battery lost $($high - [double]$v.Value)% of its capacity in the last 90 days (now $($v.Value)%) - faster than usual; keeping it between 20 and 80% charged, and cool, slows that." }
    }
    $from = Format-RunTime $Now.AddDays(-30)
    foreach ($v in @($Values | Where-Object Measure -eq 'Drive wear %')) {
        $earlier = @($Rows | Where-Object { $_.Measure -eq $v.Measure -and $_.Item -eq $v.Item -and $_.Run -ge $from } |
            ForEach-Object { [double]$_.Value })
        if (-not $earlier.Count) { continue }
        $low = ($earlier | Measure-Object -Minimum).Minimum
        $worn = [double]$v.Value
        if ($worn - $low -ge 5) { "$($v.Item) wore $($worn - $low)% in the last 30 days (now $worn% worn) - much faster than usual; check what is writing to it." }
    }
}

# How many minutes each run in $History took, by its time: 'Run minutes' in $Trends, as steps that run side by side take less
# than their minutes together; those together for a run of before that was kept.
function Get-RunLengths($History, $Trends) {
    $length = @{}
    foreach ($r in @($History)) { if ($r) { $length[[string]$r.Run] += [double]$r.Minutes } }
    foreach ($t in @($Trends)) { if ($t.Measure -eq 'Run minutes' -and $length.ContainsKey([string]$t.Run) -and "$($t.Value)" -match '^\d+(\.\d+)?$') { $length[[string]$t.Run] = [double]$t.Value } }
    foreach ($k in @($length.Keys)) { $length[$k] = [math]::Round($length[$k], 1) }
    $length
}

# Chart points (Date, Value, Series) from trends.csv rows of the given measures. $SeriesBy: 'Item'
# (one line per drive, say) or 'Measure' (one line per measure).
function Get-TrendPoints($Rows, [string[]]$Measures, [string]$SeriesBy = 'Item') {
    $Rows | Where-Object { $_.Measure -in $Measures -and "$($_.Value)" -match '^-?\d+(\.\d+)?$' } | ForEach-Object {
        [pscustomobject]@{ Date = [datetime]$_.Run; Value = [double]$_.Value; Series = "$($_.$SeriesBy)" }
    }
}

# Adds up points per week (Monday to Sunday) and series: for counts such as crashes per run.
function ConvertTo-WeeklyPoints($Points) {
    @($Points) | Group-Object { $_.Date.Date.AddDays(-(([int]$_.Date.DayOfWeek + 6) % 7)).ToString('yyyy-MM-dd') }, Series | ForEach-Object {
        $first = $_.Group[0]
        $monday = $first.Date.Date.AddDays(-(([int]$first.Date.DayOfWeek + 6) % 7))
        [pscustomobject]@{ Date = $monday; Value = ($_.Group | Measure-Object Value -Sum).Sum; Series = $first.Series; Label = "week of $($monday.ToString('yyyy-MM-dd'))" }
    }
}

# A chart's legend: a coloured square and a name per entry (@{ Name; Class }).
function ConvertTo-ChartLegend($Entries) {
    '<p class="legend">' + ((@($Entries) | ForEach-Object { "<span><i class=`"$($_.Class)`"></i>$(ConvertTo-HtmlText $_.Name)</span>" }) -join '') + '</p>'
}

# A small line chart as inline SVG, for History.html. $Points: objects with Date ([datetime]), Value,
# and optionally Series (one line each, with a legend) and Label (instead of the date in tooltips).
# $Line: an optional dashed reference line (e.g. MinFreeSpaceGB) with $LineLabel.
function ConvertTo-SvgChart($Points, [string]$Unit, [double]$Line = -1, [string]$LineLabel = '') {
    $pts = @($Points | Sort-Object Date)
    if ($pts.Count -lt 2) { return '<p class="sub">The chart appears after a few runs.</p>' }
    $names = @($pts | ForEach-Object { "$($_.Series)" } | Select-Object -Unique)
    $legend = $names.Count -gt 1 -or ($names.Count -eq 1 -and $names[0])
    $w = 600; $h = 200; $left = 52; $right = 12; $top = 12; $bottom = 28
    $t0 = $pts[0].Date; $span = [math]::Max(($pts[-1].Date - $t0).TotalHours, 1)
    $max = [math]::Max(($pts | Measure-Object Value -Maximum).Maximum, $Line) * 1.1
    if ($max -le 0) { $max = 1 }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $xOf = { param($d) [math]::Round($left + ($d - $t0).TotalHours / $span * ($w - $left - $right), 1) }
    $yOf = { param($v) [math]::Round($top + (1 - $v / $max) * ($h - $top - $bottom), 1) }

    # The legend is HTML above the drawing, so it wraps and stays readable on a phone.
    $s = @()
    if ($legend) { $s += ConvertTo-ChartLegend @(for ($i = 0; $i -lt $names.Count; $i++) { @{ Name = $names[$i]; Class = "c$($i % 6)" } }) }
    $s += @("<svg viewBox=`"0 0 $w $h`" class=`"plot`" role=`"img`">")
    foreach ($f in 0, 0.5, 1) {
        $v = $max / 1.1 * $f; $y = & $yOf $v
        $s += "<line x1=`"$left`" x2=`"$($w - $right)`" y1=`"$y`" y2=`"$y`" class=`"grid`"/>"
        $s += "<text x=`"$($left - 6)`" y=`"$($y + 4)`" text-anchor=`"end`" class=`"axis`">$([math]::Round($v, $(if ($max -lt 5) { 1 } else { 0 })).ToString($inv))</text>"
    }
    if ($Line -ge 0) {
        $y = & $yOf $Line
        $s += "<line x1=`"$left`" x2=`"$($w - $right)`" y1=`"$y`" y2=`"$y`" class=`"limit`"/>"
        $s += "<text x=`"$($w - $right)`" y=`"$($y - 4)`" text-anchor=`"end`" class=`"axis`">$(ConvertTo-HtmlText $LineLabel)</text>"
    }
    for ($i = 0; $i -lt $names.Count; $i++) {
        $c = "c$($i % 6)"
        $mine = @($pts | Where-Object { "$($_.Series)" -eq $names[$i] })
        $what = if ($names[$i]) { "$(ConvertTo-HtmlText $names[$i]) - " } else { '' }
        if ($mine.Count -gt 1) {
            $coords = ($mine | ForEach-Object { "$((& $xOf $_.Date).ToString($inv)),$((& $yOf $_.Value).ToString($inv))" }) -join ' '
            $s += "<polyline points=`"$coords`" class=`"series $c`"/>"
        }
        foreach ($p in $mine) {
            $when = if ($p.Label) { $p.Label } else { $p.Date.ToString('yyyy-MM-dd HH:mm') }
            $s += "<circle cx=`"$((& $xOf $p.Date).ToString($inv))`" cy=`"$((& $yOf $p.Value).ToString($inv))`" r=`"3`" class=`"dot $c$(if ($p.Class) { " $($p.Class)" })`"><title>$what$(ConvertTo-HtmlText $when): $($p.Value) $Unit</title></circle>"
        }
    }
    $fmt = if ($span -lt 48) { 'yyyy-MM-dd HH:mm' } else { 'yyyy-MM-dd' }   # runs within two days: show the times
    $s += "<text x=`"$left`" y=`"$($h - 8)`" class=`"axis`">$($pts[0].Date.ToString($fmt))</text>"
    $s += "<text x=`"$($w - $right)`" y=`"$($h - 8)`" text-anchor=`"end`" class=`"axis`">$($pts[-1].Date.ToString($fmt))</text>"
    $s += '</svg>'
    $s -join ''
}

# ----- Run time by step -----

# Where each run's time went (history.csv rows): one entry per run (its last $Runs, oldest first)
# with Run and Parts (step -> minutes) for the $Top steps that took the most time over those runs,
# the rest together as 'Other'. Also Steps: those step names, biggest first, then 'Other'.
function Get-RunTimeByStep($History, [int]$Runs = 30, [int]$Top = 5) {
    $byRun = @($History | Group-Object Run | Sort-Object Name | Select-Object -Last $Runs)
    $totals = @{}
    foreach ($g in $byRun) { foreach ($r in $g.Group) { $totals[$r.Step] = [double]$totals[$r.Step] + [double]$r.Minutes } }
    $big = @($totals.Keys | Where-Object { $totals[$_] -gt 0 } | Sort-Object { $totals[$_] } -Descending | Select-Object -First $Top)
    $rows = @(foreach ($g in $byRun) {
        $parts = [ordered]@{}
        foreach ($s in $big) { $parts[$s] = 0.0 }
        $parts['Other'] = 0.0
        foreach ($r in $g.Group) { $k = if ($big -contains $r.Step) { $r.Step } else { 'Other' }; $parts[$k] += [double]$r.Minutes }
        [pscustomobject]@{ Run = $g.Name; Parts = $parts }
    })
    @{ Runs = $rows; Steps = @($big) + @('Other') }
}

# Stacked bars of Get-RunTimeByStep: a bar per run, a colour per step.
function ConvertTo-SvgStackedBars($Data) {
    $rows = @($Data.Runs)
    if ($rows.Count -lt 2) { return '<p class="sub">The chart appears after a few runs.</p>' }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $w = 600; $h = 200; $left = 52; $right = 12; $top = 12; $bottom = 28
    $sum = { param($r) ($r.Parts.Values | Measure-Object -Sum).Sum }
    $max = [math]::Max((@($rows | ForEach-Object { & $sum $_ }) | Measure-Object -Maximum).Maximum, 0.1) * 1.1
    $slot = ($w - $left - $right) / $rows.Count
    $bw = [math]::Max(2, [math]::Min(28, $slot * 0.7))
    $yOf = { param($v) $top + (1 - $v / $max) * ($h - $top - $bottom) }
    $steps = @($Data.Steps)
    $classes = @(for ($j = 0; $j -lt $steps.Count; $j++) { if ($steps[$j] -eq 'Other') { 'co' } else { "c$($j % 6)" } })
    $s = @(ConvertTo-ChartLegend @(for ($j = 0; $j -lt $steps.Count; $j++) { @{ Name = $steps[$j]; Class = $classes[$j] } }))
    $s += @("<svg viewBox=`"0 0 $w $h`" class=`"plot`" role=`"img`">")
    foreach ($f in 0, 0.5, 1) {
        $v = $max / 1.1 * $f; $y = [math]::Round((& $yOf $v), 1)
        $s += "<line x1=`"$left`" x2=`"$($w - $right)`" y1=`"$y`" y2=`"$y`" class=`"grid`"/>"
        $s += "<text x=`"$($left - 6)`" y=`"$($y + 4)`" text-anchor=`"end`" class=`"axis`">$([math]::Round($v, $(if ($max -lt 5) { 1 } else { 0 })).ToString($inv))</text>"
    }
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $x = [math]::Round($left + $slot * $i + ($slot - $bw) / 2, 1)
        $base = 0.0
        for ($j = 0; $j -lt $steps.Count; $j++) {
            $m = [double]$rows[$i].Parts[$steps[$j]]
            if ($m -le 0) { continue }
            $y1 = & $yOf ($base + $m); $y0 = & $yOf $base
            $s += "<rect x=`"$($x.ToString($inv))`" y=`"$([math]::Round($y1, 1).ToString($inv))`" width=`"$([math]::Round($bw, 1).ToString($inv))`" height=`"$([math]::Round($y0 - $y1, 1).ToString($inv))`" class=`"bar $($classes[$j])`">" +
                  "<title>$(ConvertTo-HtmlText $rows[$i].Run) - $(ConvertTo-HtmlText $steps[$j]): $([math]::Round($m, 1).ToString($inv)) min</title></rect>"
            $base += $m
        }
    }
    $s += "<text x=`"$left`" y=`"$($h - 8)`" class=`"axis`">$(ConvertTo-HtmlText $rows[0].Run)</text>"
    $s += "<text x=`"$($w - $right)`" y=`"$($h - 8)`" text-anchor=`"end`" class=`"axis`">$(ConvertTo-HtmlText $rows[-1].Run)</text>"
    $s += '</svg>'
    $s -join ''
}

# ----- Health score -----

# The newest status of each step: from $History (history.csv rows), with this run's $Results on
# top, so a run of only some steps still has the others' last word. Rows older than $Days don't count.
function Get-LatestStatuses($History, $Results = @{}, [int]$Days = 30) {
    $from = Format-RunTime (Get-Date).AddDays(-$Days) 'yyyy-MM-dd'
    $latest = @{}
    foreach ($r in (Get-NewestStepRows $History).Values) { if ([string]::CompareOrdinal($r.Run, $from) -ge 0) { $latest[[string]$r.Step] = "$($r.Status)" } }
    if ($Results) { foreach ($k in @($Results.Keys)) { $latest[$k] = "$($Results[$k])" } }
    $latest
}

# The areas of the health score that checks look at, each with its points (Of), its main check (Key) and its checks.
$HealthAreas = @(
    @{ Name = 'Security'; Of = 30; Key = 'Security status'; Steps = @('Security status', 'Defender definitions', 'Defender scan', 'Certificates and passwords', 'Windows Update') }
    @{ Name = 'Drives'; Of = 20; Key = 'Disk and battery health'; Steps = @('Disk and battery health', 'System file check') }
    @{ Name = 'Crashes'; Of = 15; Steps = @('Windows status') }
    @{ Name = 'Backups'; Of = 15; Steps = @('Backups') }
)

# How healthy the PC is, 0-100, from the checks' last results ($Statuses: step -> status) and the
# free space on the Windows drive ($Drives from Get-DiskSpace): @{ Score; Parts } with a part per
# area: Name, Points, Of and Why (what took points off). A check that passed gives its share, one
# with warnings half (the whole area half, when it's the area's main one); one that failed to run, or didn't run, says nothing, and areas with nothing
# known are left out (the score is of what's known). $null when nothing is known.
function Get-HealthScore($Statuses, $Drives, [hashtable]$Settings) {
    $parts = @(foreach ($a in $HealthAreas) {
        $known = 0; $warned = @()
        foreach ($s in $a.Steps) {
            $status = if ($Statuses) { "$($Statuses[$s])" }
            if ($status -notlike 'OK*') { continue }
            $known++
            if ($status -like '*warnings*') { $warned += $s }
        }
        if (-not $known) { continue }
        $share = ($known - $warned.Count * 0.5) / $known
        # A failing drive, or protection that's off, isn't made up for by the other checks.
        if ($a.Key -and $warned -contains $a.Key) { $share = [math]::Min($share, 0.5) }
        [pscustomobject]@{ Name = $a.Name; Points = [math]::Round($a.Of * $share); Of = $a.Of
                           Why = $(if ($warned.Count) { "warnings from $($warned -join ', ')" } else { '' }) }
    })
    # Space: full marks from 20% or 100 GB free (on a big drive), none at MinFreeSpaceGB or 5% free (and 10 GB).
    $sys = @($Drives | Where-Object { $_.Drive -eq $env:SystemDrive -and $_.SizeGB -gt 0 } | Select-Object -First 1)
    if ($sys.Count) {
        $d = $sys[0]; $pct = $d.FreeGB / $d.SizeGB
        $share = if ($d.FreeGB -lt [double]$Settings.MinFreeSpaceGB) { 0 } else { [math]::Max(0.0, [math]::Min(1.0, [math]::Max(($pct - 0.05) / 0.15, ($d.FreeGB - 10) / 90))) }
        $parts += [pscustomobject]@{ Name = 'Space'; Points = [math]::Round(20 * $share); Of = 20
                                     Why = $(if ($share -lt 1) { "$($d.FreeGB) GB free on $($d.Drive) ($([math]::Round($pct * 100))%)" } else { '' }) }
    }
    if (-not $parts.Count) { return $null }
    $points = 0.0; $of = 0.0
    foreach ($p in $parts) { $points += $p.Points; $of += $p.Of }
    @{ Score = [int][math]::Round(100 * $points / $of); Parts = $parts }
}

# "Health 87/100 - Security 27/30 (warnings from Defender scan), ..." for summaries.
function Format-HealthScore($Health) {
    if (-not $Health) { return '' }
    "Health $($Health.Score)/100 - " + ((@($Health.Parts) | ForEach-Object { "$($_.Name) $($_.Points)/$($_.Of)$(if ($_.Why) { " ($($_.Why))" })" }) -join ', ')
}

# How far the health score fell since the saved one ($Previous, Get-SavedHealthScore) when it fell by
# $MinDrop points or more: @{ From; To; When (of the previous one); Lost (lines such as "Backups 15 ->
# 8 (no backups found)"); Text }; $null otherwise, or when $MinDrop is 0.
function Get-HealthDrop($Previous, $Health, [int]$MinDrop) {
    if ($MinDrop -le 0 -or -not $Previous -or -not $Health) { return $null }
    $drop = [int]$Previous.Score - [int]$Health.Score
    if ($drop -lt $MinDrop) { return $null }
    $before = @{}
    foreach ($p in @($Previous.Parts)) { $before["$($p.Name)"] = [int]$p.Points }
    $lost = @(foreach ($p in @($Health.Parts)) {
        if ($before.ContainsKey("$($p.Name)") -and [int]$p.Points -lt $before["$($p.Name)"]) {
            "$($p.Name) $($before["$($p.Name)"]) -> $($p.Points)$(if ($p.Why) { " ($($p.Why))" })"
        }
    })
    $text = "Health score down $drop points: $($Previous.Score) -> $($Health.Score) since $($Previous.When)$(if ($lost.Count) { ". $($lost -join '; ')" })."
    @{ From = [int]$Previous.Score; To = [int]$Health.Score; When = "$($Previous.When)"; Lost = $lost; Text = $text }
}

# The last health score, kept in update-logs\state\health.json: @{ When; Score; Parts } or $null.
function Save-HealthScore($Health, [string]$LogRoot = $Run.LogRoot) {
    if (-not $Health) { return }
    Save-StateFile (Join-Path $LogRoot 'state\health.json') (ConvertTo-Json -InputObject @{ When = Format-RunTime (Get-Date); Score = $Health.Score; Parts = @($Health.Parts) } -Depth 4)
}
function Get-SavedHealthScore([string]$LogRoot = $Run.LogRoot) {
    $file = Join-Path $LogRoot 'state\health.json'
    if (Test-Path -LiteralPath $file) { try { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json } catch { $null } }
}
