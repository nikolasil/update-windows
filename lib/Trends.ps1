# Trends across runs: update-logs\trends.csv gets one row per run with measurements of the PC
# (free space on C: for now), which warn about worrying changes and are charted in History.html.
# To track something new: add a column in Add-TrendRow's caller (update.ps1) and a chart in
# Write-HistoryPage.

function Get-TrendsPath { Join-Path $Run.LogRoot 'trends.csv' }

function Get-TrendRows {
    $path = Get-TrendsPath
    if (Test-Path -LiteralPath $path) { @(Import-Csv -LiteralPath $path) } else { @() }
}

# Appends this run's measurements ($Values: column -> value) and drops rows older than two years.
function Add-TrendRow([System.Collections.IDictionary]$Values) {
    $row = [ordered]@{ Run = $Run.Started.ToString('yyyy-MM-dd HH:mm') }
    # Numbers with a dot whatever the language of Windows, so they read back the same.
    foreach ($k in $Values.Keys) {
        $v = $Values[$k]
        $row[$k] = if ($v -is [IFormattable]) { $v.ToString($null, [Globalization.CultureInfo]::InvariantCulture) } else { $v }
    }
    $keepFrom = (Get-Date).AddYears(-2).ToString('yyyy-MM-dd')
    $rows = @(Get-TrendRows | Where-Object { $_.Run -ge $keepFrom }) + [pscustomobject]$row
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    $rows | Export-Csv -LiteralPath (Get-TrendsPath) -NoTypeInformation -Encoding UTF8
}

# Free space and size of the Windows drive, in GB.
function Get-DiskSpace {
    $d = Get-PSDrive $env:SystemDrive.TrimEnd(':')
    @{ FreeGB = [math]::Round($d.Free / 1GB, 1); SizeGB = [math]::Round(($d.Free + $d.Used) / 1GB, 1) }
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

# Warnings about free space on C:, from earlier runs' rows and the free space now:
# - it dropped by DiskDropWarnGB or more since the last run;
# - at the rate of the last 30 days it will be below MinFreeSpaceGB (when runs are cancelled)
#   within DiskForecastDays.
function Get-DiskTrendWarnings($Rows, [double]$FreeGB, [hashtable]$Settings, [datetime]$Now = (Get-Date)) {
    $drive = $env:SystemDrive
    $rows = @($Rows | Where-Object { "$($_.FreeGB)" -match '^\d+(\.\d+)?$' } | Sort-Object Run)
    if (-not $rows.Count) { return }

    $last = $rows[-1]
    $drop = [double]$last.FreeGB - $FreeGB
    if ($Settings.DiskDropWarnGB -gt 0 -and $drop -ge $Settings.DiskDropWarnGB) {
        "$drive has $([math]::Round($drop, 1)) GB less free space than at the last run ($($last.Run)): $($last.FreeGB) -> $FreeGB GB."
    }

    if ($Settings.DiskForecastDays -gt 0 -and $FreeGB -gt $Settings.MinFreeSpaceGB) {
        $from = $Now.AddDays(-30)
        $recent = @($rows | Where-Object { [datetime]$_.Run -ge $from })
        if ($recent.Count -ge 3) {
            $x = @($recent | ForEach-Object { ([datetime]$_.Run - $from).TotalDays }) + ($Now - $from).TotalDays
            $y = @($recent | ForEach-Object { [double]$_.FreeGB }) + $FreeGB
            $span = $x[-1] - $x[0]
            $perDay = Get-Slope $x $y
            if ($span -ge 5 -and $perDay -lt -0.05) {
                $days = [math]::Floor(($FreeGB - $Settings.MinFreeSpaceGB) / -$perDay)
                if ($days -le $Settings.DiskForecastDays) {
                    "$drive is filling up by about $([math]::Round(-$perDay, 1)) GB a day (last $([math]::Round($span)) days). " +
                    "At that rate it will have less than $($Settings.MinFreeSpaceGB) GB free - when update runs are cancelled - in about $days days."
                }
            }
        }
    }
}

# A small line chart as inline SVG, for History.html. $Points: objects with Date ([datetime]) and
# Value. $Line: an optional dashed reference line (e.g. MinFreeSpaceGB) with $LineLabel.
function ConvertTo-SvgChart($Points, [string]$Unit, [double]$Line = -1, [string]$LineLabel = '') {
    $pts = @($Points | Sort-Object Date)
    if ($pts.Count -lt 2) { return '<p class="sub">The chart appears after a few runs.</p>' }
    $w = 900; $h = 200; $left = 48; $right = 12; $top = 12; $bottom = 28
    $t0 = $pts[0].Date; $span = [math]::Max(($pts[-1].Date - $t0).TotalHours, 1)
    $max = [math]::Max(($pts | Measure-Object Value -Maximum).Maximum, $Line) * 1.1
    if ($max -le 0) { $max = 1 }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $xOf = { param($d) [math]::Round($left + ($d - $t0).TotalHours / $span * ($w - $left - $right), 1) }
    $yOf = { param($v) [math]::Round($top + (1 - $v / $max) * ($h - $top - $bottom), 1) }

    $s = @("<svg viewBox=`"0 0 $w $h`" width=`"100%`" role=`"img`" style=`"max-width:${w}px`">")
    foreach ($f in 0, 0.5, 1) {
        $v = $max / 1.1 * $f; $y = & $yOf $v
        $s += "<line x1=`"$left`" x2=`"$($w - $right)`" y1=`"$y`" y2=`"$y`" class=`"grid`"/>"
        $s += "<text x=`"$($left - 6)`" y=`"$($y + 4)`" text-anchor=`"end`" class=`"axis`">$([math]::Round($v).ToString($inv))</text>"
    }
    if ($Line -ge 0) {
        $y = & $yOf $Line
        $s += "<line x1=`"$left`" x2=`"$($w - $right)`" y1=`"$y`" y2=`"$y`" class=`"limit`"/>"
        $s += "<text x=`"$($w - $right)`" y=`"$($y - 4)`" text-anchor=`"end`" class=`"axis`">$(ConvertTo-HtmlText $LineLabel)</text>"
    }
    $coords = ($pts | ForEach-Object { "$((& $xOf $_.Date).ToString($inv)),$((& $yOf $_.Value).ToString($inv))" }) -join ' '
    $s += "<polyline points=`"$coords`" class=`"series`"/>"
    foreach ($p in $pts) {
        $s += "<circle cx=`"$((& $xOf $p.Date).ToString($inv))`" cy=`"$((& $yOf $p.Value).ToString($inv))`" r=`"3`" class=`"dot`"><title>$($p.Date.ToString('yyyy-MM-dd HH:mm')): $($p.Value) $Unit</title></circle>"
    }
    $fmt = if ($span -lt 48) { 'yyyy-MM-dd HH:mm' } else { 'yyyy-MM-dd' }   # runs within two days: show the times
    $s += "<text x=`"$left`" y=`"$($h - 8)`" class=`"axis`">$($pts[0].Date.ToString($fmt))</text>"
    $s += "<text x=`"$($w - $right)`" y=`"$($h - 8)`" text-anchor=`"end`" class=`"axis`">$($pts[-1].Date.ToString($fmt))</text>"
    $s += '</svg>'
    $s -join ''
}
