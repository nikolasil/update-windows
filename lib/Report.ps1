# Run history and HTML reports.
#   update-logs\history.csv                       one row per step per run (kept for LogRetentionMonths)
#   update-logs\Report\<yyyy-MM>\<date>_<time>.html  the report of one run (the notification opens it)
#   update-logs\History.html                      every run in one table, to spot steps getting slower
# Uses $Run (created in update.ps1) for LogRoot, Started, Results, Notes, Minutes and Settings.

function Get-HistoryPath { Join-Path $Run.LogRoot 'history.csv' }

# ----- What changed: app lists from before and after the run (Save-AppLists in lib\StepHelpers.ps1) -----

# Reads one saved list as name -> version. Returns $null for files it doesn't know.
function Read-AppList([string]$Path) {
    $list = @{}
    $name = Split-Path $Path -Leaf
    switch -Regex ($name) {
        '^installed-programs\.csv$' { Import-Csv -LiteralPath $Path | ForEach-Object { $list[$_.DisplayName] = $_.DisplayVersion } }
        '^(store-apps|powershell-modules)\.txt$' {
            Get-Content -LiteralPath $Path | Where-Object { $_ -match '^(.+) (\S+)$' } | ForEach-Object { $list[$Matches[1]] = $Matches[2] }
        }
        '^vscode-extensions\.txt$' {
            Get-Content -LiteralPath $Path | Where-Object { $_ -match '^(.+)@(\S+)$' } | ForEach-Object { $list[$Matches[1]] = $Matches[2] }
        }
        '^pip-.+\.txt$' {
            Get-Content -LiteralPath $Path | Where-Object { $_ -match '^([^=\s]+)==(\S+)$' } | ForEach-Object { $list[$Matches[1]] = $Matches[2] }
        }
        '^npm-global\.json$' {
            $deps = (Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).dependencies
            if ($deps) { $deps.PSObject.Properties | ForEach-Object { $list[$_.Name] = $_.Value.version } }
        }
        '^chocolatey\.config$' {
            ([xml](Get-Content -LiteralPath $Path -Raw)).packages.package | Where-Object { $_ } | ForEach-Object { $list[$_.id] = $_.version }
        }
        default { return $null }
    }
    $list
}

# Label for a saved list in the "What changed" table.
function Get-AppListLabel([string]$FileName) {
    switch -Regex ($FileName) {
        '^installed-programs' { 'Programs' }
        '^store-apps'         { 'Store apps' }
        '^powershell-modules' { 'PowerShell modules' }
        '^vscode-extensions'  { 'VS Code extensions' }
        '^pip-(.+)\.txt$'     { "pip (Python $($Matches[1]))" }
        '^npm-global'         { 'npm' }
        '^chocolatey'         { 'Chocolatey' }
        default               { $FileName }
    }
}

# Everything that was added, removed or changed version between two app list folders.
# Lists missing from either side are skipped (e.g. a tool installed during the run).
function Compare-AppLists([string]$BeforeDir, [string]$AfterDir) {
    foreach ($after in @(Get-ChildItem -LiteralPath $AfterDir -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
        $beforePath = Join-Path $BeforeDir $after.Name
        if (-not (Test-Path -LiteralPath $beforePath)) { continue }
        try { $a = Read-AppList $after.FullName; $b = Read-AppList $beforePath } catch { continue }
        if ($null -eq $a -or $null -eq $b) { continue }
        $label = Get-AppListLabel $after.Name
        foreach ($n in (@($a.Keys) + @($b.Keys) | Sort-Object -Unique)) {
            if ("$($b[$n])" -ne "$($a[$n])" -or ($b.ContainsKey($n) -ne $a.ContainsKey($n))) {
                [pscustomobject]@{ List = $label; Name = $n; Before = $b[$n]; After = $a[$n] }
            }
        }
    }
}

function Get-RunHistory {
    $path = Get-HistoryPath
    if (Test-Path -LiteralPath $path) { @(Import-Csv -LiteralPath $path) } else { @() }
}

# Appends this run's steps to history.csv and drops rows older than LogRetentionMonths.
function Add-RunHistory {
    $path = Get-HistoryPath
    $runId = $Run.Started.ToString('yyyy-MM-dd HH:mm')
    $keepFrom = (Get-Date).AddMonths(-$Run.Settings.LogRetentionMonths).ToString('yyyy-MM-dd')
    $rows = @(Get-RunHistory | Where-Object { $_.Run -ge $keepFrom })
    $rows += foreach ($name in $Run.Results.Keys) {
        [pscustomobject]@{ Run = $runId; Step = $name; Status = $Run.Results[$name]; Minutes = $Run.Minutes[$name]; Note = $Run.Notes[$name] }
    }
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    $rows | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding UTF8
}

function Get-Median([double[]]$Values) {
    if (-not $Values.Count) { return $null }
    $s = @($Values | Sort-Object); $m = [math]::Floor($s.Count / 2)
    if ($s.Count % 2) { $s[$m] } else { ($s[$m - 1] + $s[$m]) / 2 }
}

# Usual minutes per step: the median of its successful runs before this one (needs 3 or more).
function Get-UsualMinutes($History) {
    $runId = $Run.Started.ToString('yyyy-MM-dd HH:mm')
    $usual = @{}
    $History | Where-Object { $_.Run -ne $runId -and $_.Status -like 'OK*' } | Group-Object Step | ForEach-Object {
        if ($_.Count -ge 3) { $usual[$_.Name] = Get-Median @($_.Group | ForEach-Object { [double]$_.Minutes }) }
    }
    $usual
}

# Steps that took more than twice as long as usual (and at least 2 minutes more).
function Get-SlowSteps($Usual) {
    foreach ($name in $Run.Results.Keys) {
        $now = [double]$Run.Minutes[$name]; $was = $Usual[$name]
        if ($null -ne $was -and $now -gt 2 * $was -and $now - $was -ge 2) {
            [pscustomobject]@{ Step = $name; Minutes = $now; Usual = $was }
        }
    }
}

function ConvertTo-HtmlText([string]$Text) { [System.Net.WebUtility]::HtmlEncode($Text) }

function Get-StatusClass([string]$Status) {
    if ($Status -eq 'OK') { 'ok' } elseif ($Status -like 'OK*') { 'warn' } else { 'fail' }
}

$ReportStyle = @'
<style>
  body { font: 14px/1.45 "Segoe UI", system-ui, sans-serif; margin: 2rem auto; max-width: 70rem; padding: 0 1rem; color: #1f2328; background: #fff; }
  h1 { font-size: 1.5rem; margin-bottom: .25rem; } h2 { font-size: 1.1rem; margin-top: 2rem; }
  .sub { color: #59636e; margin-top: 0; }
  table { border-collapse: collapse; width: 100%; }
  th, td { text-align: left; padding: .4rem .6rem; border-bottom: 1px solid #d1d9e0; vertical-align: top; }
  th { background: #f6f8fa; font-weight: 600; }
  td.num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
  .ok { color: #1a7f37; } .warn { color: #9a6700; } .fail { color: #d1242f; font-weight: 600; }
  .cell-ok { background: #dafbe1; } .cell-warn { background: #fff8c5; } .cell-fail { background: #ffebe9; }
  .box { border-left: 4px solid #9a6700; background: #fff8c5; padding: .5rem 1rem; margin: 1rem 0; }
  .box.red { border-color: #d1242f; background: #ffebe9; }
  a { color: #0969da; }
  h3 { font-size: 1rem; margin-top: 1.5rem; }
  nav.top { position: sticky; top: 0; z-index: 1; display: flex; flex-wrap: wrap; gap: .25rem 1.25rem; padding: .6rem 0; background: #fff; border-bottom: 1px solid #d1d9e0; }
  nav.top a { text-decoration: none; } nav.top a:hover { text-decoration: underline; } nav.top a.home { font-weight: 600; color: inherit; }
  h2[id], h3[id], tr.month { scroll-margin-top: 3.5rem; }
  .jump a { margin-right: 1rem; } tr.month th { background: #eaeef2; }
  svg .grid { stroke: #d1d9e0; } svg .axis { fill: #59636e; font-size: 11px; }
  svg .series { fill: none; stroke: #0969da; stroke-width: 2; } svg .dot { fill: #0969da; }
  svg .limit { stroke: #d1242f; stroke-dasharray: 5 4; }
  svg .c1.series { stroke: #bc4c00; } svg .c1.dot { fill: #bc4c00; } svg .c2.series { stroke: #1a7f37; } svg .c2.dot { fill: #1a7f37; }
  svg .c3.series { stroke: #8250df; } svg .c3.dot { fill: #8250df; } svg .c4.series { stroke: #bf3989; } svg .c4.dot { fill: #bf3989; }
  svg .c5.series { stroke: #59636e; } svg .c5.dot { fill: #59636e; }
  @media (prefers-color-scheme: dark) {
    svg .grid { stroke: #30363d; } svg .axis { fill: #9198a1; } svg .series { stroke: #4493f8; } svg .dot { fill: #4493f8; }
    svg .limit { stroke: #f85149; }
    svg .c1.series { stroke: #f0883e; } svg .c1.dot { fill: #f0883e; } svg .c2.series { stroke: #3fb950; } svg .c2.dot { fill: #3fb950; }
    svg .c3.series { stroke: #a371f7; } svg .c3.dot { fill: #a371f7; } svg .c4.series { stroke: #db61a2; } svg .c4.dot { fill: #db61a2; }
    svg .c5.series { stroke: #9198a1; } svg .c5.dot { fill: #9198a1; }
    body { color: #e6edf3; background: #0d1117; } th { background: #161b22; } th, td { border-color: #30363d; }
    .sub { color: #9198a1; } .ok { color: #3fb950; } .warn { color: #d29922; } .fail { color: #f85149; }
    .cell-ok { background: #12261e; } .cell-warn { background: #272115; } .cell-fail { background: #2d1214; }
    .box { background: #272115; } .box.red { background: #2d1214; } a { color: #4493f8; }
    nav.top { background: #0d1117; border-color: #30363d; } tr.month th { background: #21262d; }
  }
</style>
'@

# Writes the HTML report of this run and returns its path.
# $Info: Warnings (settings, checks before the run, free space trend), Suggestions, Restart, Slow, Usual.
function Write-RunReport([hashtable]$Info) {
    $dir = Join-Path (Join-Path $Run.LogRoot 'Report') $Run.Month
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "$($Run.Started.ToString('yyyy-MM-dd_HHmmss')).html"

    $failed = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' })
    $total = [math]::Round((($Run.Minutes.Values | Measure-Object -Sum).Sum), 1)
    $h = @("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Update run $($Run.Started.ToString('yyyy-MM-dd HH:mm'))</title>$ReportStyle</head><body>")
    $h += "<h1>Update run - $($Run.Started.ToString('dddd d MMMM yyyy, HH:mm'))</h1>"
    $h += "<p class=`"sub`">$($Run.Results.Count) steps, $total min on $(ConvertTo-HtmlText $env:COMPUTERNAME). " +
          $(if ($failed.Count) { "<span class=`"fail`">$($failed.Count) failed.</span>" } else { '<span class="ok">Nothing failed.</span>' }) + '</p>'

    if ($Info.Restart) { $h += '<div class="box red"><strong>Restart required</strong> to finish installing updates.</div>' }
    foreach ($w in @($Info.Warnings)) { $h += "<div class=`"box`">$(ConvertTo-HtmlText $w)</div>" }

    $h += '<table><thead><tr><th>Step</th><th>Result</th><th>Minutes</th><th>Usually</th><th>Note</th><th>Log</th></tr></thead><tbody>'
    $slowNames = @($Info.Slow | ForEach-Object Step)
    foreach ($name in $Run.Results.Keys) {
        $status = $Run.Results[$name]
        $usual = $Info.Usual[$name]
        $mins = "$($Run.Minutes[$name])$(if ($slowNames -contains $name) { ' <span class="warn" title="more than twice as long as usual">(slow)</span>' })"
        $log = Join-Path (Join-Path (Join-Path $Run.LogRoot $name) $Run.Month) "$($Run.Today).log"
        $h += "<tr><td>$(ConvertTo-HtmlText $name)</td><td class=`"$(Get-StatusClass $status)`">$(ConvertTo-HtmlText $status)</td>" +
              "<td class=`"num`">$mins</td><td class=`"num`">$(if ($null -ne $usual) { $usual })</td>" +
              "<td>$(ConvertTo-HtmlText $Run.Notes[$name])</td><td><a href=`"$(([Uri]$log).AbsoluteUri)`">log</a></td></tr>"
    }
    $h += '</tbody></table>'

    if ($null -ne $Info.Changes) {
        $changes = @($Info.Changes)
        $h += "<h2>What changed ($($changes.Count))</h2>"
        if (-not $changes.Count) { $h += '<p>No installed app or package changed version.</p>' }
        else {
            $h += '<table><thead><tr><th>Where</th><th>Name</th><th>Before</th><th>After</th></tr></thead><tbody>'
            foreach ($c in $changes) {
                $h += "<tr><td>$(ConvertTo-HtmlText $c.List)</td><td>$(ConvertTo-HtmlText $c.Name)</td>" +
                      "<td>$(if ($c.Before) { ConvertTo-HtmlText $c.Before } else { '<em>new</em>' })</td>" +
                      "<td>$(if ($c.After) { ConvertTo-HtmlText $c.After } else { '<em>removed</em>' })</td></tr>"
            }
            $h += '</tbody></table>'
        }
    }

    if (@($Info.Suggestions).Count) {
        $h += '<h2>Could also be updated</h2><p>No step updates these yet. Ready-made steps are in the <code>suggested-steps</code> folder.</p><ul>'
        foreach ($s in $Info.Suggestions) { $h += "<li>$(ConvertTo-HtmlText $s.Name)$(if ($s.Note) { " - $(ConvertTo-HtmlText $s.Note)" })</li>" }
        $h += '</ul>'
    }
    $history = Join-Path $Run.LogRoot 'History.html'
    $h += "<p class=`"sub`"><a href=`"$(([Uri]$history).AbsoluteUri)`">All runs</a></p></body></html>"
    Set-Content -LiteralPath $path -Value $h -Encoding UTF8
    $path
}

# The report of each run, by its Run text ('yyyy-MM-dd HH:mm'): a link relative to History.html.
function Get-ReportLinks {
    $links = @{}
    $dir = Join-Path $Run.LogRoot 'Report'
    if (-not (Test-Path -LiteralPath $dir)) { return $links }
    foreach ($f in Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.html' -File) {
        if ($f.BaseName -match '^(\d{4}-\d{2}-\d{2})_(\d{2})(\d{2})') {
            $links["$($Matches[1]) $($Matches[2]):$($Matches[3])"] = "Report/$($f.Directory.Name)/$($f.Name)"
        }
    }
    $links
}

# Rewrites History.html from history.csv: a bar of links at the top that stays in view, the last run,
# then charts in sections (disk space, runs, health) and one row per run (newest first, by month),
# each linking to its report.
function Write-HistoryPage {
    $rows = @(Get-RunHistory)
    $path = Join-Path $Run.LogRoot 'History.html'
    $runs = @($rows | Group-Object Run | Sort-Object Name -Descending)
    # Steps in the order they ran most recently, then any that only ran before.
    $steps = @($runs | ForEach-Object { $_.Group.Step } | Select-Object -Unique)
    $usual = @{}
    $rows | Where-Object { $_.Status -like 'OK*' } | Group-Object Step | ForEach-Object {
        $usual[$_.Name] = Get-Median @($_.Group | ForEach-Object { [double]$_.Minutes })
    }
    $reports = Get-ReportLinks
    $nav = [ordered]@{}   # id -> link text, in page order
    $b = @()

    # The last run: how it went, what didn't go well, and its report.
    if ($runs.Count) {
        $last = $runs[0]
        $nav['last'] = 'Last run'
        $total = [math]::Round((($last.Group | ForEach-Object { [double]$_.Minutes } | Measure-Object -Sum).Sum), 1)
        $bad = @($last.Group | Where-Object { (Get-StatusClass $_.Status) -ne 'ok' } | Sort-Object { (Get-StatusClass $_.Status) -ne 'fail' }, Step)
        $failed = @($bad | Where-Object { (Get-StatusClass $_.Status) -eq 'fail' }).Count
        $result = if ($failed) { "<span class=`"fail`">$failed failed</span>" }
                  elseif ($bad.Count) { "<span class=`"warn`">$($bad.Count) with warnings</span>" }
                  else { '<span class="ok">all OK</span>' }
        $b += "<h2 id=`"last`">Last run: $(ConvertTo-HtmlText $last.Name)</h2>"
        $link = if ($reports[$last.Name]) { " <a href=`"$($reports[$last.Name])`">Open its report</a>" }
        $b += "<p>$($last.Group.Count) steps, $total min, $result.$link</p>"
        if ($bad.Count) {
            $b += '<ul>'
            foreach ($x in $bad) {
                $b += "<li><span class=`"$(Get-StatusClass $x.Status)`">$(ConvertTo-HtmlText $x.Step)</span>: " +
                      "$(ConvertTo-HtmlText $x.Status)$(if ($x.Note) { " - $(ConvertTo-HtmlText $x.Note)" })</li>"
            }
            $b += '</ul>'
        }
    }

    # Free space on each drive (disk-space.csv), the Windows drive first, then the others by letter.
    # Hover a dot for its value.
    $nav['space'] = 'Disk space'
    $b += '<h2 id="space">Disk space</h2>'
    $min = $Run.Settings.MinFreeSpaceGB
    $space = @(Get-DiskSpaceRows | Where-Object { "$($_.FreeGB)" -match '^\d+(\.\d+)?$' })
    $byDrive = @($space | Group-Object Drive | Sort-Object { $_.Name -ne $env:SystemDrive }, Name)
    if ($byDrive.Count -gt 1) {
        $b += '<p class="jump">' + (($byDrive | ForEach-Object { "<a href=`"#drive-$($_.Name.TrimEnd(':'))`">$($_.Name)</a>" }) -join ' ') + '</p>'
    }
    if (-not $byDrive.Count) {
        $b += '<h3>Free space (GB)</h3>'
        $b += ConvertTo-SvgChart @() 'GB'
    }
    foreach ($g in $byDrive) {
        $latest = @($g.Group | Sort-Object Run)[-1]
        $b += "<h3 id=`"drive-$($g.Name.TrimEnd(':'))`">Free space on $(ConvertTo-HtmlText (Get-DriveTitle $latest)) (GB of $($latest.SizeGB))</h3>"
        $label = if ($g.Name -eq $env:SystemDrive) { "runs are cancelled below $min GB" } else { "warns when heading below $min GB" }
        $b += ConvertTo-SvgChart @($g.Group | ForEach-Object { [pscustomobject]@{ Date = [datetime]$_.Run; Value = [double]$_.FreeGB } }) 'GB' $min $label
    }

    # How long runs take (history.csv) and how many apps they update (trends.csv).
    $nav['runs'] = 'Runs'
    $b += '<h2 id="runs">Runs</h2>'
    $length = @($runs | ForEach-Object {
        [pscustomobject]@{ Date = [datetime]$_.Name; Value = [math]::Round((($_.Group | ForEach-Object { [double]$_.Minutes } | Measure-Object -Sum).Sum), 1) } })
    $b += '<h3>Run length (minutes)</h3>'
    $b += ConvertTo-SvgChart $length 'min'

    # Measurements from trends.csv; a chart shows up once its measure has been recorded.
    $trendRows = @(Get-TrendRows)
    $charts = @(
        @{ Section = 'runs'; Title = 'Apps updated per week'; Measures = @('Apps updated'); By = 'Measure'; Weekly = $true; Unit = 'apps' }
        @{ Section = 'health'; Title = 'Crashes per week'; Measures = @('Blue screens', 'Unexpected shutdowns', 'App crashes', 'App hangs'); By = 'Measure'; Weekly = $true; Unit = '' }
        @{ Section = 'health'; Title = 'Startup time (seconds)'; Measures = @('Startup seconds'); By = 'Measure'; Unit = 's' }
        @{ Section = 'health'; Title = 'Drive wear (%)'; Measures = @('Drive wear %'); By = 'Item'; Unit = '%' }
        @{ Section = 'health'; Title = 'Drive temperature (C)'; Measures = @('Drive temperature C'); By = 'Item'; Unit = 'C' }
        @{ Section = 'health'; Title = 'Battery capacity (% of new)'; Measures = @('Battery capacity %'); By = 'Measure'; Unit = '%' }
    )
    foreach ($c in $charts) {
        $pts = @(Get-TrendPoints $trendRows $c.Measures $c.By)
        if (-not $pts.Count) { continue }
        if ($c.Weekly) { $pts = @(ConvertTo-WeeklyPoints $pts) }
        # One measure on its own needs no legend.
        if ($c.By -eq 'Measure' -and $c.Measures.Count -eq 1) { $pts = @($pts | ForEach-Object { $_.Series = ''; $_ }) }
        if ($c.Section -eq 'health' -and -not $nav.Contains('health')) {
            $nav['health'] = 'Health'
            $b += '<h2 id="health">Health</h2>'
        }
        $b += "<h3>$($c.Title)</h3>"
        $b += ConvertTo-SvgChart $pts $c.Unit
    }

    # Every run, newest first, in months; the month links jump to each.
    $nav['every'] = 'Every run'
    $months = @($runs | ForEach-Object { $_.Name.Substring(0, 7) } | Select-Object -Unique)
    $monthName = { param($m) ([datetime]"$m-01").ToString('MMMM yyyy', [Globalization.CultureInfo]::InvariantCulture) }
    $b += '<h2 id="every">Every run</h2>'
    $b += "<p class=`"sub`">Each cell is the step's minutes, coloured by its result; hover for its note. " +
          'Bold: more than twice as long as the step usually takes. Click a run to open its report.</p>'
    if ($months.Count -gt 1) {
        $b += '<p class="jump">' + (($months | ForEach-Object { "<a href=`"#m-$_`">$(& $monthName $_)</a>" }) -join ' ') + '</p>'
    }
    $b += '<div style="overflow-x:auto"><table><thead><tr><th>Run</th><th>Total min</th>'
    foreach ($s in $steps) { $b += "<th>$(ConvertTo-HtmlText $s)</th>" }
    $b += '</tr></thead><tbody><tr><td><em>usually</em></td><td></td>'
    foreach ($s in $steps) { $b += "<td class=`"num`"><em>$(if ($null -ne $usual[$s]) { [math]::Round($usual[$s], 1) })</em></td>" }
    $b += '</tr>'
    $month = $null
    foreach ($r in $runs) {
        if ($r.Name.Substring(0, 7) -ne $month) {
            $month = $r.Name.Substring(0, 7)
            $b += "<tr class=`"month`" id=`"m-$month`"><th colspan=`"$($steps.Count + 2)`">$(& $monthName $month)</th></tr>"
        }
        $byStep = @{}; foreach ($x in $r.Group) { $byStep[$x.Step] = $x }
        $total = [math]::Round((($r.Group | ForEach-Object { [double]$_.Minutes } | Measure-Object -Sum).Sum), 1)
        $name = ConvertTo-HtmlText $r.Name
        if ($reports[$r.Name]) { $name = "<a href=`"$($reports[$r.Name])`">$name</a>" }
        $b += "<tr><td style=`"white-space:nowrap`">$name</td><td class=`"num`">$total</td>"
        foreach ($s in $steps) {
            $x = $byStep[$s]
            if (-not $x) { $b += '<td></td>'; continue }
            $m = [double]$x.Minutes
            $slow = $null -ne $usual[$s] -and $m -gt 2 * $usual[$s] -and $m - $usual[$s] -ge 2
            $text = if ($slow) { "<strong>$m</strong>" } else { "$m" }
            $b += "<td class=`"num cell-$(Get-StatusClass $x.Status)`" title=`"$(ConvertTo-HtmlText "$($x.Status) - $($x.Note)")`">$text</td>"
        }
        $b += '</tr>'
    }
    $b += '</tbody></table></div>'

    $h = @("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Update history</title>$ReportStyle</head><body>")
    $h += '<nav class="top"><a class="home" href="#">Update history</a>' +
          (($nav.Keys | ForEach-Object { "<a href=`"#$_`">$($nav[$_])</a>" }) -join '') + '</nav>'
    $h += '<h1>Update history</h1>'
    $h += "<p class=`"sub`">$($runs.Count) runs.</p>"
    $h += $b
    $h += '</body></html>'
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    Set-Content -LiteralPath $path -Value $h -Encoding UTF8
    $path
}
