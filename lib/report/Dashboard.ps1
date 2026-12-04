# Reports (loaded by lib\Report.ps1). The dashboard page.

# ----- Dashboard page -----

# update-logs\Dashboard.html: the dashboard window as a page (Get-DashboardData), to open where the
# window can't be, e.g. on a phone. It has links to the report, the history and the month, but no
# buttons: a page can't start a run. Returns its path.
function Write-DashboardPage($Data, [datetime]$Now = (Get-Date)) {
    $h = { param($t) ConvertTo-HtmlText "$t" }
    $health = if ($Data.Health) { $Data.Health } else { $Data.Fresh }
    $class = if (-not $health) { '' } elseif ($health.Score -ge 85) { 'ok' } elseif ($health.Score -ge 60) { 'warn' } else { 'fail' }
    $reports = Get-ReportLinks
    $b = @('<h1>Update Windows</h1>', "<p class=`"sub`">The PC on $($Now.ToString('dddd d MMMM yyyy, HH:mm')).</p>")
    $b += "<p class=`"score $class`">$(if ($health) { "$($health.Score)<small>/100</small>" } else { '?' })</p>"
    $b += "<p>$(if ($health) { 'Health score' } else { 'No health score yet - it comes with the first run.' })" +
          "$(if ($Data.Health -and $Data.Health.When) { " from the run of $(& $h $Data.Health.When)" })</p>"
    if ($health) {
        $b += '<table class="facts">'
        foreach ($p in @($health.Parts)) {
            $pc = if ($p.Points -ge $p.Of) { 'ok' } elseif ($p.Points -ge $p.Of / 2) { 'warn' } else { 'fail' }
            $b += "<tr><th>$(& $h $p.Name)</th><td class=`"num $pc`">$($p.Points) / $($p.Of)</td><td>$(& $h $p.Why)</td></tr>"
        }
        $b += '</table>'
    }
    $b += '<h2>Last run</h2>'
    if ($Data.LastRun) {
        $link = if ($reports[$Data.LastRun]) { "<a href=`"$($reports[$Data.LastRun])`">$(& $h $Data.LastRun)</a>" } else { & $h $Data.LastRun }
        $b += "<p>${link}: $(& $h $Data.LastResult).</p>"
    } else { $b += '<p>None yet.</p>' }
    if (@($Data.Problems).Count) {
        $b += '<h2>Needs a look</h2><table><tr><th>Check</th><th>Result</th><th>Note</th></tr>'
        foreach ($p in @($Data.Problems)) { $b += "<tr><td>$(& $h $p.Step)</td><td class=`"$(Get-StatusClass $p.Status)`">$(& $h $p.Status)</td><td>$(& $h $p.Note)</td></tr>" }
        $b += '</table>'
    } else { $b += '<p class="ok">Nothing needs a look.</p>' }
    if (@($Data.Drives).Count) {
        $b += '<h2>Space</h2><table><tr><th>Drive</th><th>Free</th><th>Used</th></tr>'
        foreach ($d in @($Data.Drives)) {
            $pct = [math]::Round(100 * $d.FreeGB / [math]::Max(1, $d.SizeGB))
            $dc = if ($pct -lt 10) { 'fail' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }
            $b += "<tr><td>$(& $h "$($d.Drive) $($d.Label)".Trim())</td><td class=`"num $dc`">$($d.FreeGB) GB of $($d.SizeGB) GB ($pct%)</td>" +
                  "<td style=`"width:40%`"><div class=`"bar`"><div style=`"width:$(100 - $pct)%`"></div></div></td></tr>"
        }
        $b += '</table>'
    }
    $b += "<p class=`"sub`"><a href=`"History.html`">History</a> &middot; <a href=`"Monthly/$($Now.ToString('yyyy-MM')).html`">This month</a> &middot; " +
          'To update, clean up or open a window: the menu (menu.cmd) or the tray icon.</p>'
    $style = '<meta name="viewport" content="width=device-width, initial-scale=1">' + $ReportStyle +
             '<style>.score { font-size: 3.5rem; font-weight: 700; margin: .5rem 0 0; } .score small { font-size: 1.2rem; color: #59636e; }' +
             ' .bar { background: #eaeef2; height: .7rem; border-radius: 4px; } .bar div { background: #0969da; height: 100%; border-radius: 4px; }</style>'
    $path = Join-Path $Run.LogRoot 'Dashboard.html'
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    Set-Content -LiteralPath $path -Value "<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Update Windows - dashboard</title>$style</head><body>$($b -join "`n")</body></html>" -Encoding UTF8
    $path
}
