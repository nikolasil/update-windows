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
    $b = @("<h1>Update Windows: $title</h1>", '<p class="sub"><a href="../History.html">History</a></p>')
    $b += "<p>$($s.Runs) run(s), $($s.Minutes) minutes in all: <span class=`"ok`">$($s.OK) all OK</span>, <span class=`"warn`">$($s.Warned) with warnings</span>, <span class=`"fail`">$($s.Failed) with a failed step</span>.</p>"
    if ($s.Problems.Count) {
        $b += '<h2>Steps that warned or failed</h2><table><tr><th>Step</th><th>Warnings</th><th>Failed</th><th>Last note</th></tr>'
        foreach ($p in $s.Problems) { $b += "<tr><td>$(& $h $p.Step)</td><td class=`"num warn`">$($p.Warnings)</td><td class=`"num fail`">$($p.Failed)</td><td>$(& $h $p.Note)</td></tr>" }
        $b += '</table>'
    }
    $b += "<h2>Apps: $($s.Updated.Count) updated, $($s.Added.Count) added, $($s.Removed.Count) removed</h2>"
    if ($s.Updated.Count -or $s.Added.Count -or $s.Removed.Count) {
        $b += '<table><tr><th>List</th><th>App</th><th>From</th><th>To</th></tr>'
        foreach ($u in $s.Updated) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td>$(& $h $u.From)</td><td>$(& $h $u.To)</td></tr>" }
        foreach ($u in $s.Added) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td><em>new</em></td><td>$(& $h $u.After)</td></tr>" }
        foreach ($u in $s.Removed) { $b += "<tr><td>$(& $h $u.List)</td><td>$(& $h $u.Name)</td><td>$(& $h $u.Before)</td><td><em>removed</em></td></tr>" }
        $b += '</table>'
    }
    if ($s.Drives.Count) {
        $b += '<h2>Free space</h2><table><tr><th>Drive</th><th>At the first run</th><th>At the last run</th><th>Change</th></tr>'
        foreach ($d in $s.Drives) { $c = [math]::Round($d.Last - $d.First, 1); $b += "<tr><td>$($d.Drive)</td><td class=`"num`">$($d.First) GB</td><td class=`"num`">$($d.Last) GB</td><td class=`"num $(if ($c -lt -5) { 'warn' })`">$(if ($c -gt 0) { '+' })$c GB</td></tr>" }
        $b += '</table>'
    }
    $b += '<h2>Health</h2><table class="facts">'
    foreach ($k in $s.Health.Keys) { $b += "<tr><th>$k</th><td class=`"num $(if ($s.Health[$k] -and $k -in 'Blue screens', 'Unexpected shutdowns') { 'fail' })`">$($s.Health[$k])</td></tr>" }
    foreach ($w in $s.Wear) { $b += "<tr><th>$(& $h $w.Measure) - $(& $h $w.Item)</th><td class=`"num`">$($w.First) &rarr; $($w.Last)</td></tr>" }
    $b += '</table>'
    if ($s.RunNames.Count) {
        $b += '<h2>Runs</h2><p>' + (@($s.RunNames | ForEach-Object { if ($reports[$_]) { "<a href=`"../$($reports[$_])`">$(& $h $_)</a>" } else { & $h $_ } }) -join ' &middot; ') + '</p>'
    }
    $dir = Join-Path $Run.LogRoot 'Monthly'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "$Month.html"
    $html = "<!DOCTYPE html><html><head><meta charset=`"utf-8`"><title>Update Windows - $title</title>$ReportStyle</head><body>$($b -join "`n")</body></html>"
    Set-Content -LiteralPath $path -Value $html -Encoding UTF8
    $path
}
