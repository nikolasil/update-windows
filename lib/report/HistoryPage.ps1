# Reports (loaded by lib\Report.ps1). The page comparing two runs and History.html.

# A page comparing two runs ($RunA older, $RunB newer; 'yyyy-MM-dd HH:mm'): each step's result, note
# and minutes in both, the measurements and free space of both, and the installed apps and packages
# that differ between them (from the app lists saved at the end of each run). Writes
# update-logs\Compare.html and returns its path.
function Write-RunComparePage([string]$RunA, [string]$RunB) {
    if ($RunA -gt $RunB) { $RunA, $RunB = $RunB, $RunA }
    $history = @(Get-RunHistory)
    $reports = Get-ReportLinks
    $link = { param($r) $t = ConvertTo-HtmlText $r; if ($reports[$r]) { "<a href=`"$($reports[$r])`">$t</a>" } else { $t } }
    $b = @()

    # Steps.
    $a = @{}; $bb = @{}
    foreach ($r in @($history | Where-Object Run -eq $RunA)) { $a[$r.Step] = $r }
    foreach ($r in @($history | Where-Object Run -eq $RunB)) { $bb[$r.Step] = $r }
    $steps = @(@($history | Where-Object { $_.Run -in $RunA, $RunB }) | ForEach-Object Step | Select-Object -Unique)
    $differ = @($steps | Where-Object { "$($a[$_].Status)|$($a[$_].Note)" -ne "$($bb[$_].Status)|$($bb[$_].Note)" })
    $b += "<h2 id=`"steps`">Steps</h2><p class=`"sub`">$($differ.Count) of $($steps.Count) steps went differently. Rows that differ are first.</p>"
    $b += "<table><thead><tr><th>Step</th><th>$(& $link $RunA)</th><th>Note</th><th>Min</th><th>$(& $link $RunB)</th><th>Note</th><th>Min</th></tr></thead><tbody>"
    foreach ($s in @($differ) + @($steps | Where-Object { $differ -notcontains $_ })) {
        $cell = {
            param($row)
            if (-not $row) { return '<td class="sub">not run</td><td></td><td></td>' }
            "<td class=`"$(Get-StatusClass $row.Status)`">$(ConvertTo-HtmlText $row.Status)</td><td>$(ConvertTo-HtmlText $row.Note)</td><td class=`"num`">$($row.Minutes)</td>"
        }
        $b += "<tr><td>$(if ($differ -contains $s) { "<strong>$(ConvertTo-HtmlText $s)</strong>" } else { ConvertTo-HtmlText $s })</td>$(& $cell $a[$s])$(& $cell $bb[$s])</tr>"
    }
    $b += '</tbody></table>'

    # Measurements and free space.
    $trends = @(Get-TrendRows)
    $rows = @(foreach ($m in @($trends | Where-Object { $_.Run -in $RunA, $RunB } | ForEach-Object { "$($_.Measure)|$($_.Item)" } | Select-Object -Unique)) {
        $measure, $item = $m -split '\|', 2
        $va = @($trends | Where-Object { $_.Run -eq $RunA -and $_.Measure -eq $measure -and $_.Item -eq $item })
        $vb = @($trends | Where-Object { $_.Run -eq $RunB -and $_.Measure -eq $measure -and $_.Item -eq $item })
        [pscustomobject]@{ What = $measure; Of = $item; A = $(if ($va.Count) { [double]$va[0].Value }); B = $(if ($vb.Count) { [double]$vb[0].Value }) }
    })
    $disk = @(Get-DiskSpaceRows)
    foreach ($d in @($disk | Where-Object { $_.Run -in $RunA, $RunB } | ForEach-Object Drive | Select-Object -Unique)) {
        $da = @($disk | Where-Object { $_.Run -eq $RunA -and $_.Drive -eq $d }); $db = @($disk | Where-Object { $_.Run -eq $RunB -and $_.Drive -eq $d })
        $rows += [pscustomobject]@{ What = 'Free GB'; Of = $d; A = $(if ($da.Count) { [double]$da[0].FreeGB }); B = $(if ($db.Count) { [double]$db[0].FreeGB }) }
    }
    if ($rows.Count) {
        $b += '<h2 id="measurements">Measurements</h2>'
        $b += "<table><thead><tr><th>What</th><th>Of</th><th>$(ConvertTo-HtmlText $RunA)</th><th>$(ConvertTo-HtmlText $RunB)</th><th>Change</th></tr></thead><tbody>"
        foreach ($r in $rows) {
            $change = if ($null -ne $r.A -and $null -ne $r.B) { Format-Change ([math]::Round($r.B - $r.A, 1)) }
            $b += "<tr><td>$(ConvertTo-HtmlText $r.What)</td><td>$(ConvertTo-HtmlText $r.Of)</td><td class=`"num`">$($r.A)</td><td class=`"num`">$($r.B)</td><td class=`"num`">$change</td></tr>"
        }
        $b += '</tbody></table>'
    }

    # Installed apps and packages.
    $lists = @(Get-AppListRuns $Run.LogRoot)
    $la = $lists | Where-Object Run -eq $RunA | Select-Object -First 1
    $lb = $lists | Where-Object Run -eq $RunB | Select-Object -First 1
    $b += '<h2 id="apps">Installed apps and packages</h2>'
    $dirA = if ($la) { if ($la.After) { $la.After } else { $la.Before } }
    $dirB = if ($lb) { if ($lb.After) { $lb.After } else { $lb.Before } }
    if (-not $dirA -or -not $dirB) {
        $b += "<p>The lists of installed apps of $(if (-not $dirA) { ConvertTo-HtmlText $RunA } else { ConvertTo-HtmlText $RunB }) weren't saved (SaveAppLists), or were cleared.</p>"
    } else {
        $changes = @(Compare-AppLists $dirA $dirB)
        if (-not $changes.Count) { $b += '<p>The same apps and packages, at the same versions.</p>' }
        else {
            $b += "<p class=`"sub`">$($changes.Count) differ, as installed at the end of each run.</p>"
            $b += "<table><thead><tr><th>Where</th><th>Name</th><th>$(ConvertTo-HtmlText $RunA)</th><th>$(ConvertTo-HtmlText $RunB)</th></tr></thead><tbody>"
            foreach ($c in $changes) {
                $b += "<tr><td>$(ConvertTo-HtmlText $c.List)</td><td>$(ConvertTo-HtmlText $c.Name)</td>" +
                      "<td>$(if ($c.Before) { ConvertTo-HtmlText $c.Before } else { '<em>not installed</em>' })</td>" +
                      "<td>$(if ($c.After) { ConvertTo-HtmlText $c.After } else { '<em>not installed</em>' })</td></tr>"
            }
            $b += '</tbody></table>'
        }
    }

    $path = Join-Path $Run.LogRoot 'Compare.html'
    $h = @("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Runs $RunA and $RunB</title>$ReportStyle</head><body>")
    $h += '<nav class="top"><a class="home" href="#">Two runs</a><a href="#steps">Steps</a><a href="#measurements">Measurements</a><a href="#apps">Apps</a><a href="History.html">All runs</a></nav>'
    $h += "<h1>$(ConvertTo-HtmlText $RunA) and $(ConvertTo-HtmlText $RunB)</h1>"
    $h += $b
    $h += '</body></html>'
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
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

# Each step's record over the runs in history.csv ($Rows): Step, Runs, OK, Warnings, Failed, Recent
# (its last 10 rows, oldest first), LastProblem (its newest row that wasn't OK, or $null) and Last
# (its newest row). In the order of $Steps.
function Get-StepStats($Rows, [string[]]$Steps) {
    $byStep = @{}
    foreach ($g in @($Rows | Group-Object Step)) { $byStep[$g.Name] = @($g.Group | Sort-Object Run) }
    foreach ($s in $Steps) {
        $mine = @($byStep[$s])
        if (-not $mine.Count) { continue }
        $classes = @($mine | ForEach-Object { Get-StatusClass $_.Status })
        [pscustomobject]@{
            Step        = $s
            Runs        = $mine.Count
            OK          = @($classes | Where-Object { $_ -eq 'ok' }).Count
            Warnings    = @($classes | Where-Object { $_ -eq 'warn' }).Count
            Failed      = @($classes | Where-Object { $_ -eq 'fail' }).Count
            Recent      = @($mine | Select-Object -Last 10)
            LastProblem = @($mine | Where-Object { (Get-StatusClass $_.Status) -ne 'ok' } | Select-Object -Last 1)[0]
            Last        = $mine[-1]
        }
    }
}

# Steps that warned or failed in $Min or more of the last $Of runs they were in: Step, Count, Of, Last
# (the newest of those rows).
function Get-RecurringProblems($Stats, [int]$Of = 5, [int]$Min = 3) {
    foreach ($s in @($Stats)) {
        $recent = @($s.Recent | Select-Object -Last $Of)
        $bad = @($recent | Where-Object { (Get-StatusClass $_.Status) -ne 'ok' })
        if ($bad.Count -ge $Min) { [pscustomobject]@{ Step = $s.Step; Count = $bad.Count; Of = $recent.Count; Last = $bad[-1] } }
    }
}

# Rewrites History.html from history.csv: a bar of links at the top that stays in view, the last run
# and problems that keep coming back, then charts in sections (disk space, runs, health), each step's
# record, and one row per run (newest first, by month), each linking to its report.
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

    # Search: which runs mention an app or a step ("chrome", "winget failed"); the script below
    # filters the runs in the data block.
    if ($runs.Count) {
        $nav['search'] = 'Search'
        $data = @(Get-HistorySearchData $runs $reports @(Get-AppListRuns $Run.LogRoot))
        $json = (ConvertTo-Json @($data) -Depth 3 -Compress) -replace '</', '<\/'
        $b += '<h2 id="search">Search</h2>'
        $b += '<p><input id="find" type="search" placeholder="An app or a step, e.g. chrome or winget failed" style="width:100%;max-width:32rem;padding:.4rem .6rem;font:inherit" autocomplete="off"></p>'
        $b += '<div id="found" class="sub">Every word must appear on the same line. Searches all runs in history.csv and the apps they changed.</div>'
        $b += "<script type=`"application/json`" id=`"search-data`">$json</script>"
        $b += $HistorySearchScript
    }

    # Steps that keep warning or failing: worth a look even when the last run went fine.
    $stats = @(Get-StepStats $rows $steps)
    $recurring = @(Get-RecurringProblems $stats)
    if ($recurring.Count) {
        $items = $recurring | ForEach-Object {
            $when = ConvertTo-HtmlText $_.Last.Run
            if ($reports[$_.Last.Run]) { $when = "<a href=`"$($reports[$_.Last.Run])`">$when</a>" }
            "<li><strong>$(ConvertTo-HtmlText $_.Step)</strong>: $($_.Count) of its last $($_.Of) runs. Last: " +
            "<span class=`"$(Get-StatusClass $_.Last.Status)`">$(ConvertTo-HtmlText $_.Last.Status)</span> ($when)</li>"
        }
        $b += "<div class=`"box`"><strong>Keeps coming back</strong><ul>$($items -join '')</ul></div>"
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
    $b += '<h3>Where the time went (minutes per step, last 30 runs)</h3>'
    $b += ConvertTo-SvgStackedBars (Get-RunTimeByStep $rows)

    # Measurements from trends.csv; a chart shows up once its measure has been recorded.
    $trendRows = @(Get-TrendRows)
    $charts = @(
        @{ Section = 'runs'; Title = 'Apps updated per week'; Measures = @('Apps updated'); By = 'Measure'; Weekly = $true; Unit = 'apps' }
        @{ Section = 'health'; Title = 'Health score (0-100)'; Measures = @('Health score'); By = 'Measure'; Unit = '' }
        @{ Section = 'health'; Title = 'Crashes per week'; Measures = @('Blue screens', 'Unexpected shutdowns', 'App crashes', 'App hangs'); By = 'Measure'; Weekly = $true; Unit = '' }
        @{ Section = 'health'; Title = 'Startup time (seconds)'; Measures = @('Startup seconds'); By = 'Measure'; Unit = 's' }
        @{ Section = 'health'; Title = 'Drive wear (%)'; Measures = @('Drive wear %'); By = 'Item'; Unit = '%' }
        @{ Section = 'health'; Title = 'Drive temperature (C)'; Measures = @('Drive temperature C'); By = 'Item'; Unit = 'C' }
        @{ Section = 'health'; Title = 'Battery capacity (% of new)'; Measures = @('Battery capacity %'); By = 'Measure'; Unit = '%' }
        @{ Section = 'health'; Title = 'Board temperature (C)'; Measures = @('Board temperature C'); By = 'Item'; Unit = 'C' }
        @{ Section = 'health'; Title = 'Internet ping (ms)'; Measures = @('Ping ms'); By = 'Measure'; Unit = 'ms' }
        @{ Section = 'health'; Title = 'Wi-Fi signal (%)'; Measures = @('Wi-Fi signal %'); By = 'Item'; Unit = '%' }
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

    # Each step's record: how often it worked, its last 10 results, and its last problem.
    if ($stats.Count) {
        $nav['steps'] = 'Steps'
        $b += '<h2 id="steps">Steps</h2>'
        $b += '<p class="sub">How often each step worked, its last 10 results (newest on the right; hover for each), and its last problem. Click a step for a chart of its minutes over time.</p>'
        $b += '<div style="overflow-x:auto"><table><thead><tr><th>Step</th><th>Runs</th><th>OK</th><th>Warnings</th><th>Failed</th>' +
              '<th>Last 10</th><th>Usually min</th><th>Last min</th><th>Last problem</th></tr></thead><tbody>'
        $stepIds = @{}; $i = 0
        foreach ($st in $stats) { $stepIds[$st.Step] = "step-$((++$i))" }
        foreach ($st in $stats) {
            $dots = ($st.Recent | ForEach-Object { "<span class=`"dot $(Get-StatusClass $_.Status)`" title=`"$(ConvertTo-HtmlText "$($_.Run): $($_.Status)")`"></span>" }) -join ''
            $problem = ''
            if ($st.LastProblem) {
                $when = ConvertTo-HtmlText $st.LastProblem.Run
                if ($reports[$st.LastProblem.Run]) { $when = "<a href=`"$($reports[$st.LastProblem.Run])`">$when</a>" }
                $problem = "$when <span class=`"$(Get-StatusClass $st.LastProblem.Status)`" title=`"$(ConvertTo-HtmlText $st.LastProblem.Note)`">$(ConvertTo-HtmlText $st.LastProblem.Status)</span>"
            }
            $b += "<tr><td><a href=`"#$($stepIds[$st.Step])`">$(ConvertTo-HtmlText $st.Step)</a></td><td class=`"num`">$($st.Runs)</td><td class=`"num`">$($st.OK)</td>" +
                  "<td class=`"num$(if ($st.Warnings) { ' warn' })`">$($st.Warnings)</td><td class=`"num$(if ($st.Failed) { ' fail' })`">$($st.Failed)</td>" +
                  "<td style=`"white-space:nowrap`">$dots</td><td class=`"num`">$(if ($null -ne $usual[$st.Step]) { [math]::Round($usual[$st.Step], 1) })</td>" +
                  "<td class=`"num`">$($st.Last.Minutes)</td><td>$problem</td></tr>"
        }
        $b += '</tbody></table></div>'
        # Each step's minutes over its runs, the dots coloured by how it went; hover a dot for its result.
        $b += '<h3>Each step over time</h3>'
        foreach ($st in $stats) {
            $mine = @($rows | Where-Object { $_.Step -eq $st.Step } | Sort-Object Run)
            $pts = @($mine | ForEach-Object {
                [pscustomobject]@{ Date = [datetime]$_.Run; Value = [double]$_.Minutes; Class = Get-StatusClass $_.Status
                                   Label = "$($_.Run), $($_.Status)$(if ($_.Note) { " - $($_.Note)" })" } })
            $b += "<details id=`"$($stepIds[$st.Step])`"><summary>$(ConvertTo-HtmlText $st.Step) <span class=`"sub`">$($mine.Count) runs</span></summary>" +
                  "$(ConvertTo-SvgChart $pts 'min')</details>"
        }
    }

    # Every run, newest first, in months; the month links jump to each. Apps: how many apps and
    # packages it updated (trends.csv).
    $apps = @{}
    foreach ($t in @($trendRows | Where-Object { $_.Measure -eq 'Apps updated' })) { $apps[$t.Run] = $t.Value }
    $nav['every'] = 'Every run'
    $months = @($runs | ForEach-Object { $_.Name.Substring(0, 7) } | Select-Object -Unique)
    $monthName = { param($m) ([datetime]"$m-01").ToString('MMMM yyyy', [Globalization.CultureInfo]::InvariantCulture) }
    $b += '<h2 id="every">Every run</h2>'
    $b += "<p class=`"sub`">Each cell is the step's minutes, coloured by its result; hover for its note. " +
          'Bold: more than twice as long as the step usually takes. Click a run to open its report.</p>'
    if ($months.Count -gt 1) {
        $b += '<p class="jump">' + (($months | ForEach-Object { "<a href=`"#m-$_`">$(& $monthName $_)</a>" }) -join ' ') + '</p>'
    }
    $b += '<div style="overflow-x:auto"><table><thead><tr><th>Run</th><th>Total min</th><th>Apps</th>'
    foreach ($s in $steps) { $b += "<th>$(ConvertTo-HtmlText $s)</th>" }
    $b += '</tr></thead><tbody><tr><td><em>usually</em></td><td></td><td></td>'
    foreach ($s in $steps) { $b += "<td class=`"num`"><em>$(if ($null -ne $usual[$s]) { [math]::Round($usual[$s], 1) })</em></td>" }
    $b += '</tr>'
    $month = $null
    foreach ($r in $runs) {
        if ($r.Name.Substring(0, 7) -ne $month) {
            $month = $r.Name.Substring(0, 7)
            $summary = if (Test-Path -LiteralPath (Join-Path $Run.LogRoot "Monthly\$month.html")) { " - <a href=`"Monthly/$month.html`">the month's summary</a>" }
            $b += "<tr class=`"month`" id=`"m-$month`"><th colspan=`"$($steps.Count + 3)`">$(& $monthName $month)$summary</th></tr>"
        }
        $byStep = @{}; foreach ($x in $r.Group) { $byStep[$x.Step] = $x }
        $total = [math]::Round((($r.Group | ForEach-Object { [double]$_.Minutes } | Measure-Object -Sum).Sum), 1)
        $name = ConvertTo-HtmlText $r.Name
        if ($reports[$r.Name]) { $name = "<a href=`"$($reports[$r.Name])`">$name</a>" }
        $b += "<tr><td style=`"white-space:nowrap`">$name</td><td class=`"num`">$total</td><td class=`"num`">$($apps[$r.Name])</td>"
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
          (($nav.Keys | ForEach-Object { "<a href=`"#$_`">$($nav[$_])</a>" }) -join '') + '<a href="Dashboard.html">Dashboard</a></nav>'
    $h += '<h1>Update history</h1>'
    $h += "<p class=`"sub`">$($runs.Count) runs.</p>"
    $h += $b
    $h += "$OpenDetailsScript</body></html>"
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    Set-Content -LiteralPath $path -Value $h -Encoding UTF8
    $path
}
