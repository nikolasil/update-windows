# Reports (loaded by lib\Report.ps1). The monthly summary.

# ----- Monthly summary (update-logs\Monthly\<yyyy-MM>.html) -----

# One month in numbers, from history.csv ($History), trends.csv ($Trends), disk-space.csv ($Space)
# and what the runs changed ($Changes: List, Name, Before, After, in run order): Runs, Minutes, OK,
# Warned, Failed (runs), Problems (Step, Warnings, Failed, Note), Updated (List, Name, From, To),
# Added, Removed, Drives (Drive, First, Last), Health (measure -> total), Wear (Item, First, Last).
function Get-MonthSummary([string]$Month, $History, $Trends, $Space, $Changes) {
    $mine = @($History | Where-Object { "$($_.Run)".StartsWith($Month) })
    $runs = @($mine | Group-Object Run | Sort-Object Name)
    $classOf = { param($g) $c = @($g.Group | ForEach-Object { Get-StatusClass $_.Status }); if ($c -contains 'fail') { 'fail' } elseif ($c -contains 'warn') { 'warn' } else { 'ok' } }
    $problems = @($mine | Where-Object { (Get-StatusClass $_.Status) -ne 'ok' } | Group-Object Step | ForEach-Object {
        $last = @($_.Group | Sort-Object Run)[-1]
        [pscustomobject]@{ Step = $_.Name; Warnings = @($_.Group | Where-Object { (Get-StatusClass $_.Status) -eq 'warn' }).Count
                           Failed = @($_.Group | Where-Object { (Get-StatusClass $_.Status) -eq 'fail' }).Count; Note = "$($last.Note)" }
    } | Sort-Object { -$_.Failed }, { -$_.Warnings }, Step)
    # Each app's first version and last version this month.
    $updated = [ordered]@{}; $added = @(); $removed = @()
    foreach ($c in @($Changes)) {
        $key = "$($c.List)|$($c.Name)"
        if (-not $c.Before) { $added += $c; continue }
        if (-not $c.After) { $removed += $c; continue }
        if ($updated.Contains($key)) { $updated[$key].To = $c.After } else { $updated[$key] = [pscustomobject]@{ List = $c.List; Name = $c.Name; From = $c.Before; To = $c.After } }
    }
    $monthSpace = @($Space | Where-Object { "$($_.Run)".StartsWith($Month) -and "$($_.FreeGB)" -match '^\d' })
    $drives = @($monthSpace | Group-Object Drive | Sort-Object Name | ForEach-Object {
        $s = @($_.Group | Sort-Object Run); [pscustomobject]@{ Drive = $_.Name; First = [double]$s[0].FreeGB; Last = [double]$s[-1].FreeGB }
    })
    $monthTrends = @($Trends | Where-Object { "$($_.Run)".StartsWith($Month) })
    $health = [ordered]@{}
    foreach ($m in 'Blue screens', 'Unexpected shutdowns', 'App crashes', 'App hangs') {
        $health[$m] = [int](@($monthTrends | Where-Object Measure -eq $m | ForEach-Object { [double]$_.Value }) | Measure-Object -Sum).Sum
    }
    $wear = @($monthTrends | Where-Object { $_.Measure -in 'Drive wear %', 'Battery capacity %' } | Group-Object Measure, Item | ForEach-Object {
        $s = @($_.Group | Sort-Object Run); [pscustomobject]@{ Measure = $s[0].Measure; Item = $s[0].Item; First = [double]$s[0].Value; Last = [double]$s[-1].Value }
    })
    @{
        Month = $Month; Runs = $runs.Count; Minutes = [math]::Round((@($mine | ForEach-Object { [double]$_.Minutes }) | Measure-Object -Sum).Sum)
        OK = @($runs | Where-Object { (& $classOf $_) -eq 'ok' }).Count; Warned = @($runs | Where-Object { (& $classOf $_) -eq 'warn' }).Count
        Failed = @($runs | Where-Object { (& $classOf $_) -eq 'fail' }).Count; RunNames = @($runs | ForEach-Object Name)
        Problems = $problems; Updated = @($updated.Values); Added = $added; Removed = $removed; Drives = $drives; Health = $health; Wear = $wear
    }
}

# Writes update-logs\Monthly\<Month>.html (this month's by default) and returns its path.
function Write-MonthPage([string]$Month = (Get-Date -Format 'yyyy-MM')) {
    $changes = @(foreach ($r in @(Get-AppListRuns $Run.LogRoot | Where-Object { $_.Run.StartsWith($Month) -and $_.Before -and $_.After } | Sort-Object Run)) {
        Get-RunAppChanges $r
    })
    $spacePath = Join-Path $Run.LogRoot 'disk-space.csv'
    $space = if (Test-Path -LiteralPath $spacePath) { @(Import-Csv -LiteralPath $spacePath) } else { @() }
    $s = Get-MonthSummary $Month @(Get-RunHistory) @(Get-TrendRows) $space $changes
    $title = ([datetime]"$Month-01").ToString('MMMM yyyy', [Globalization.CultureInfo]::InvariantCulture)
    $reports = Get-ReportLinks
    $h = { param($t) ConvertTo-HtmlText "$t" }
    $sections = [ordered]@{}
    $b = @("<h1>Update Windows: $title</h1>", "<p class=`"lead`">$(Format-Count $s.Runs 'run'), $(Format-Count $s.Minutes 'minute') in all.</p>")
    $tile = { param($Class, $Number, $Text) "<div class=`"card`"><b>$Number</b>$(if ($Class) { Get-StatusIcon $Class })$Text</div>" }
    $b += '<div class="tiles">' + (& $tile 'ok' $s.OK 'all OK') + (& $tile 'warn' $s.Warned 'with warnings') + (& $tile 'fail' $s.Failed 'with a failed step') +
          (& $tile '' $s.Updated.Count $(if ($s.Updated.Count -eq 1) { 'app updated' } else { 'apps updated' })) + '</div>'
    if ($s.Problems.Count) {
        $sections['problems'] = 'Warned or failed'
        $b += '<h2 id="problems">Steps that warned or failed</h2><div class="card"><table><thead><tr><th>Step</th><th class="num">Warnings</th><th class="num">Failed</th><th>Last note</th></tr></thead><tbody>'
        foreach ($p in $s.Problems) {
            $b += "<tr><td>$(Get-StatusIcon $(if ($p.Failed) { 'fail' } else { 'warn' }))$(& $h $p.Step)</td><td class=`"num$(if ($p.Warnings) { ' warn' })`">$($p.Warnings)</td>" +
                  "<td class=`"num$(if ($p.Failed) { ' fail' })`">$($p.Failed)</td><td>$(& $h $p.Note)</td></tr>"
        }
        $b += '</tbody></table></div>'
    }
    $sections['apps'] = 'Apps'
    $b += "<h2 id=`"apps`">Apps: $($s.Updated.Count) updated, $($s.Added.Count) added, $($s.Removed.Count) removed</h2>"
    if ($s.Updated.Count -or $s.Added.Count -or $s.Removed.Count) {
        $b += '<div class="card"><table><thead><tr><th>List</th><th>App</th><th>From</th><th>To</th></tr></thead><tbody>'
        foreach ($u in $s.Updated) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td>$(& $h $u.From)</td><td>$(& $h $u.To)</td></tr>" }
        foreach ($u in $s.Added) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td><em>new</em></td><td>$(& $h $u.After)</td></tr>" }
        foreach ($u in $s.Removed) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td>$(& $h $u.Before)</td><td><em>removed</em></td></tr>" }
        $b += '</tbody></table></div>'
    } else { $b += '<p>No installed app or package changed version.</p>' }
    if ($s.Drives.Count) {
        $sections['space'] = 'Free space'
        $b += '<h2 id="space">Free space</h2><div class="card"><table><thead><tr><th>Drive</th><th class="num">At the first run</th><th class="num">At the last run</th><th class="num">Change</th></tr></thead><tbody>'
        foreach ($d in $s.Drives) { $c = [math]::Round($d.Last - $d.First, 1); $b += "<tr><td>$(& $h $d.Drive)</td><td class=`"num`">$($d.First) GB</td><td class=`"num`">$($d.Last) GB</td><td class=`"num$(if ($c -lt -5) { ' warn' })`">$(if ($c -gt 0) { '+' })$c GB</td></tr>" }
        $b += '</tbody></table></div>'
    }
    $sections['health'] = 'Health'
    $b += '<h2 id="health">Health</h2><div class="card"><table class="facts"><tbody>'
    foreach ($k in $s.Health.Keys) { $b += "<tr><th>$k</th><td class=`"num$(if ($s.Health[$k] -and $k -in 'Blue screens', 'Unexpected shutdowns') { ' fail' })`">$($s.Health[$k])</td></tr>" }
    foreach ($w in $s.Wear) { $b += "<tr><th>$(& $h $w.Measure) - $(& $h $w.Item)</th><td class=`"num`">$($w.First) &rarr; $($w.Last)</td></tr>" }
    $b += '</tbody></table></div>'
    if ($s.RunNames.Count) {
        $sections['runs'] = 'Runs'
        $b += '<h2 id="runs">Runs</h2><p class="jump">' + (@($s.RunNames | ForEach-Object { if ($reports[$_]) { "<a href=`"../$($reports[$_])`">$(& $h $_)</a>" } else { "<span>$(& $h $_)</span>" } }) -join '') + '</p>'
    }
    $dir = Join-Path $Run.LogRoot 'Monthly'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "$Month.html"
    $html = Format-ReportPage "Update Windows - $title" 'Update Windows' $sections ([ordered]@{ '../History.html' = 'History' }) $b
    Set-Content -LiteralPath $path -Value $html -Encoding UTF8
    $path
}
