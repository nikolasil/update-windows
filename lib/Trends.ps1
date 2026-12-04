# Trends across runs: update-logs\disk-space.csv gets one row per drive per run with its free
# space, which warns about worrying changes and is charted in History.html.

function Get-DiskSpacePath { Join-Path $Run.LogRoot 'disk-space.csv' }

function Get-DiskSpaceRows {
    $path = Get-DiskSpacePath
    if (Test-Path -LiteralPath $path) { @(Import-Csv -LiteralPath $path) } else { @() }
}

# A drive's name for messages and charts: "C:", or "D: (Data)" when it has a label.
function Get-DriveTitle($Drive) { if ($Drive.Label) { "$($Drive.Drive) ($($Drive.Label))" } else { "$($Drive.Drive)" } }

# Appends this run's free space ($Drives, from Get-DiskSpace) and drops rows older than two years.
function Add-DiskSpaceRows($Drives) {
    $when = $Run.Started.ToString('yyyy-MM-dd HH:mm')
    $inv = [Globalization.CultureInfo]::InvariantCulture   # numbers with a dot whatever the language of Windows
    $keepFrom = (Get-Date).AddYears(-2).ToString('yyyy-MM-dd')
    $rows = @(Get-DiskSpaceRows | Where-Object { $_.Run -ge $keepFrom })
    foreach ($d in $Drives) {
        $rows += [pscustomobject][ordered]@{
            Run = $when; Drive = $d.Drive; Label = $d.Label
            FreeGB = ([double]$d.FreeGB).ToString($inv); SizeGB = ([double]$d.SizeGB).ToString($inv)
        }
    }
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    $rows | Export-Csv -LiteralPath (Get-DiskSpacePath) -NoTypeInformation -Encoding UTF8
}

# Free space and size of each local fixed drive, in GB, the Windows drive first:
# @{ Drive = 'C:'; Label; FreeGB; SizeGB }.
function Get-DiskSpace {
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction Stop | Where-Object { $_.Size -gt 0 })
    $disks | Sort-Object { $_.DeviceID -ne $env:SystemDrive }, DeviceID | ForEach-Object {
        @{ Drive = $_.DeviceID; Label = "$($_.VolumeName)"; FreeGB = [math]::Round($_.FreeSpace / 1GB, 1); SizeGB = [math]::Round($_.Size / 1GB, 1) }
    }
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
# - it dropped by DiskDropWarnGB or more since the last run;
# - at the rate of the last 30 days it will be below MinFreeSpaceGB within DiskForecastDays (on the
#   Windows drive, that's when update runs are cancelled).
function Get-DiskTrendWarnings($Rows, $Drive, [hashtable]$Settings, [datetime]$Now = (Get-Date)) {
    $name = Get-DriveTitle $Drive
    $freeGB = [double]$Drive.FreeGB
    $mine = @($Rows | Where-Object { $_.Drive -eq $Drive.Drive -and "$($_.FreeGB)" -match '^\d+(\.\d+)?$' } | Sort-Object Run)
    if (-not $mine.Count) { return }

    $last = $mine[-1]
    $drop = [double]$last.FreeGB - $freeGB
    if ($Settings.DiskDropWarnGB -gt 0 -and $drop -ge $Settings.DiskDropWarnGB) {
        "$name has $([math]::Round($drop, 1)) GB less free space than at the last run ($($last.Run)): $($last.FreeGB) -> $freeGB GB."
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
