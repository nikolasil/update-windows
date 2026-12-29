# Reports (loaded by lib\Report.ps1). The dashboard page.

# ----- Dashboard page -----

# update-logs\Dashboard.html: the dashboard window as a page (Get-DashboardData), to open where the
# window can't be, e.g. on a phone. It has links to the report, the history and the month, but no
# buttons: a page can't start a run. Returns its path.
function Write-DashboardPage($Data, [datetime]$Now = (Get-Date)) {
    $h = { param($t) ConvertTo-HtmlText "$t" }
    $health = if ($Data.Health) { $Data.Health } else { $Data.Fresh }
    $reports = Get-ReportLinks
    # Failed checks first, then warnings.
    $problems = @($Data.Problems | Where-Object { $_ } | Sort-Object { (Get-StatusClass $_.Status) -ne 'fail' }, Step)
    $failed = @($problems | Where-Object { (Get-StatusClass $_.Status) -eq 'fail' }).Count
    $headline = if (-not $Data.LastRun -and -not $problems.Count) { 'No runs yet' }
                elseif ($failed) { "$(Format-Count $failed 'step') failed$(if ($problems.Count -gt $failed) { ", $($problems.Count - $failed) with warnings" })" }
                elseif ($problems.Count) { "Nothing failed, $(Format-Count $problems.Count 'thing needs' 'things need') a look" }
                else { 'Everything is fine' }
    $sections = [ordered]@{}
    $b = @("<h1>$headline</h1>", "<p class=`"lead`">The PC on $($Now.ToString('dddd d MMMM yyyy, HH:mm')).</p>")
    if ($Data.LastRun) {
        $link = if ($reports[$Data.LastRun]) { "<a href=`"$($reports[$Data.LastRun])`">$(& $h $Data.LastRun)</a>" } else { & $h $Data.LastRun }
        $b += "<p>Last run: ${link}, $(& $h $Data.LastResult).</p>"
    } else { $b += '<p>Last run: none yet.</p>' }
    if ($health) {
        $b += Get-HealthCard $health "Health score of 100$(if ($Data.Health -and $Data.Health.When) { "<br>from the run of<br>$(& $h $Data.Health.When)" })"
    } else { $b += '<p class="card pad">No health score yet - it comes with the first run.</p>' }

    $sections['look'] = 'Needs a look'
    $b += '<h2 id="look">Needs a look</h2><ul class="card rows">'
    foreach ($p in $problems) {
        # The note says what it is; the step and its result go under it.
        $title = if ($p.Note) { "$($p.Note)".Substring(0, 1).ToUpper() + "$($p.Note)".Substring(1) } else { "$($p.Step)" }
        $class = Get-StatusClass $p.Status
        $b += "<li>$(Get-StatusIcon $class)$(& $h $title)<div class=`"sub`">$(& $h $p.Step) - <span class=`"$class`">$(Get-StatusWord $p.Status)</span></div></li>"
    }
    if (-not $problems.Count) { $b += "<li>$(Get-StatusIcon 'ok')Nothing needs a look.</li>" }
    $b += '</ul>'

    if (@($Data.Drives).Count) {
        $sections['space'] = 'Space'
        $b += '<h2 id="space">Space</h2><div class="tiles">'
        foreach ($d in @($Data.Drives)) {
            $pct = [math]::Round(100 * $d.FreeGB / [math]::Max(1, $d.SizeGB))
            $dc = if ($pct -lt 10) { 'fail' } elseif ($pct -lt 20) { 'warn' } else { 'ok' }
            $icon = if ($dc -ne 'ok') { Get-StatusIcon $dc }
            $b += "<div class=`"card`"><div>$icon$(& $h "$($d.Drive) $($d.Label)".Trim())</div><b>$($d.FreeGB) GB free</b>" +
                  "<i class=`"meter $(if ($dc -ne 'ok') { $dc })`"><u style=`"width:$(100 - $pct)%`"></u></i><div class=`"sub`" style=`"margin-top:8px`">of $($d.SizeGB) GB ($pct% free)$(if ($dc -eq 'fail') { ', almost full' } elseif ($dc -eq 'warn') { ', running low' })</div></div>"
        }
        $b += '</div>'
    }
    $b += '<p class="sub">To update, clean up or open a window: the menu (menu.cmd) or the tray icon.</p>'
    $html = Format-ReportPage 'Update Windows - dashboard' 'Update Windows' $sections ([ordered]@{ 'History.html' = 'History'; "Monthly/$($Now.ToString('yyyy-MM')).html" = 'This month' }) $b
    $path = Join-Path $Run.LogRoot 'Dashboard.html'
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    Set-Content -LiteralPath $path -Value $html -Encoding UTF8
    $path
}
