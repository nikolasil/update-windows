# Run history and HTML reports.
#   update-logs\history.csv                       one row per step per run (kept for LogRetentionMonths)
#   update-logs\Report\<yyyy-MM>\<date>_<time>.html  the report of one run (the notification opens it)
#   update-logs\History.html                      every run in one table, to spot steps getting slower
# Uses $Run (created in update.ps1) for LogRoot, Started, Results, Notes, Minutes and Settings.

function Get-HistoryPath { Join-Path $Run.LogRoot 'history.csv' }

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
  .box.green { border-color: #1a7f37; background: #dafbe1; }
  details { border: 1px solid #d1d9e0; border-radius: 6px; padding: .35rem .8rem; margin: .4rem 0; scroll-margin-top: 3.5rem; }
  summary { cursor: pointer; font-weight: 600; } summary .sub { font-weight: normal; }
  pre { white-space: pre-wrap; word-break: break-word; font: 12px/1.4 Consolas, monospace; background: #f6f8fa; padding: .5rem .7rem; max-height: 24rem; overflow: auto; border-radius: 4px; }
  pre.look { background: #fff8c5; }
  table.facts { width: auto; } table.facts th { background: none; padding-right: 2rem; white-space: nowrap; }
  td.num.fail { color: #d1242f; }
  .dot { display: inline-block; width: .7rem; height: .7rem; border-radius: 2px; margin-right: 2px; vertical-align: middle; }
  .dot.ok { background: #1a7f37; } .dot.warn { background: #d4a017; } .dot.fail { background: #d1242f; }
  .box ul { margin: .3rem 0 0; }
  svg .grid { stroke: #d1d9e0; } svg .axis { fill: #59636e; font-size: 11px; }
  svg .series { fill: none; stroke: #0969da; stroke-width: 2; } svg .dot { fill: #0969da; }
  svg .limit { stroke: #d1242f; stroke-dasharray: 5 4; }
  svg .c1.series { stroke: #bc4c00; } svg .c1.dot { fill: #bc4c00; } svg .c2.series { stroke: #1a7f37; } svg .c2.dot { fill: #1a7f37; }
  svg .c3.series { stroke: #8250df; } svg .c3.dot { fill: #8250df; } svg .c4.series { stroke: #bf3989; } svg .c4.dot { fill: #bf3989; }
  svg .c5.series { stroke: #59636e; } svg .c5.dot { fill: #59636e; }
  svg .dot.ok { fill: #1a7f37; } svg .dot.warn { fill: #d4a017; } svg .dot.fail { fill: #d1242f; }
  svg .bar { fill: #0969da; } svg .c1.bar { fill: #bc4c00; } svg .c2.bar { fill: #1a7f37; } svg .c3.bar { fill: #8250df; } svg .c4.bar { fill: #bf3989; } svg .c5.bar { fill: #59636e; }
  @media (prefers-color-scheme: dark) {
    svg .grid { stroke: #30363d; } svg .axis { fill: #9198a1; } svg .series { stroke: #4493f8; } svg .dot { fill: #4493f8; }
    svg .limit { stroke: #f85149; }
    svg .c1.series { stroke: #f0883e; } svg .c1.dot { fill: #f0883e; } svg .c2.series { stroke: #3fb950; } svg .c2.dot { fill: #3fb950; }
    svg .c3.series { stroke: #a371f7; } svg .c3.dot { fill: #a371f7; } svg .c4.series { stroke: #db61a2; } svg .c4.dot { fill: #db61a2; }
    svg .c5.series { stroke: #9198a1; } svg .c5.dot { fill: #9198a1; }
    svg .bar { fill: #4493f8; } svg .c1.bar { fill: #f0883e; } svg .c2.bar { fill: #3fb950; } svg .c3.bar { fill: #a371f7; } svg .c4.bar { fill: #db61a2; } svg .c5.bar { fill: #9198a1; }
    body { color: #e6edf3; background: #0d1117; } th { background: #161b22; } th, td { border-color: #30363d; }
    .sub { color: #9198a1; } .ok { color: #3fb950; } .warn { color: #d29922; } .fail { color: #f85149; }
    .cell-ok { background: #12261e; } .cell-warn { background: #272115; } .cell-fail { background: #2d1214; }
    .box { background: #272115; } .box.red { background: #2d1214; } a { color: #4493f8; }
    nav.top { background: #0d1117; border-color: #30363d; } tr.month th { background: #21262d; }
    .box.green { background: #12261e; } details { border-color: #30363d; } pre { background: #161b22; } pre.look { background: #272115; }
    table.facts th { background: none; }
  }
</style>
'@

# Opens a closed <details> section when a link jumps to it.
$OpenDetailsScript = @'
<script>
function openTarget() { var e = document.getElementById(location.hash.slice(1)); if (e && e.tagName === 'DETAILS') { e.open = true; e.scrollIntoView(); } }
window.addEventListener('hashchange', openTarget); openTarget();
</script>
'@

# The History page's search box: shows the runs with a line holding every word typed, newest first.
$HistorySearchScript = @'
<script>
(function () {
  var data = JSON.parse(document.getElementById('search-data').textContent);
  var box = document.getElementById('find'), out = document.getElementById('found'), hint = out.innerHTML;
  function esc(s) { return String(s).replace(/[&<>"]/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }
  function run() {
    var words = box.value.toLowerCase().split(/\s+/).filter(function (w) { return w; });
    if (!words.length) { out.className = 'sub'; out.innerHTML = hint; return; }
    var hits = [], shown = 0;
    data.forEach(function (r) {
      var lines = (r.Lines || []).filter(function (l) { var t = l.toLowerCase(); return words.every(function (w) { return t.indexOf(w) >= 0; }); });
      if (lines.length) hits.push({ r: r, lines: lines });
    });
    out.className = '';
    if (!hits.length) { out.innerHTML = '<p class="sub">No run mentions that.</p>'; return; }
    var html = '<p class="sub">' + hits.length + ' run(s), newest first; the last was ' + esc(hits[0].r.Run) + '.</p><ul>';
    hits.slice(0, 100).forEach(function (h) {
      var name = h.r.Report ? '<a href="' + esc(h.r.Report) + '">' + esc(h.r.Run) + '</a>' : esc(h.r.Run);
      html += '<li>' + name + ': ' + h.lines.map(esc).join('; ') + '</li>';
    });
    if (hits.length > 100) html += '<li class="sub">... and ' + (hits.length - 100) + ' older run(s).</li>';
    out.innerHTML = html + '</ul>';
  }
  box.addEventListener('input', run);
})();
</script>
'@

# Facts about this PC for the report: the Windows version and when the PC last started.
function Get-RunContext {
    $os = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $name = "$($os.ProductName)"
    # Windows 11 still calls itself Windows 10 there; its builds start at 22000.
    if ([int]"0$($os.CurrentBuild)" -ge 22000) { $name = $name -replace 'Windows 10', 'Windows 11' }
    $boot = try { (Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).LastBootUpTime } catch { $null }
    @{ Windows = "$name $($os.DisplayVersion) (build $($os.CurrentBuild).$($os.UBR))".Trim(); LastBoot = $boot }
}

# How the steps of run $RunId went compared with the run before it (history.csv rows): Worse (OK ->
# warnings or failed, warnings -> failed) and Better, as rows of this run; Previous is that run's Run.
function Compare-WithPreviousRun($History, [string]$RunId) {
    $rows = @($History)
    $prev = @($rows | Where-Object { $_.Run -lt $RunId } | Sort-Object Run | Select-Object -Last 1 | ForEach-Object Run)
    if (-not $prev.Count) { return @{ Previous = $null; Worse = @(); Better = @() } }
    $prev = $prev[0]
    $rank = @{ ok = 0; warn = 1; fail = 2 }
    $before = @{}
    foreach ($r in @($rows | Where-Object { $_.Run -eq $prev })) { $before[$r.Step] = $rank[(Get-StatusClass $r.Status)] }
    $worse = @(); $better = @()
    foreach ($r in @($rows | Where-Object { $_.Run -eq $RunId })) {
        if (-not $before.ContainsKey($r.Step)) { continue }
        $now = $rank[(Get-StatusClass $r.Status)]
        if ($now -gt $before[$r.Step]) { $worse += $r } elseif ($now -lt $before[$r.Step]) { $better += $r }
    }
    @{ Previous = $prev; Worse = $worse; Better = $better }
}

# This run's measurements ($Measured: Measure, Item, Value) with the last value recorded before it
# ($Before: trends.csv rows): Measure, Item, Value, Previous and Change ($null when there's none).
function Get-MeasurementChanges($Measured, $Before) {
    foreach ($m in @($Measured)) {
        $last = @($Before | Where-Object { $_.Measure -eq $m.Measure -and $_.Item -eq $m.Item } | Sort-Object Run | Select-Object -Last 1)
        $now = [double]$m.Value
        $prev = $(if ($last.Count) { [double]$last[0].Value } else { $null })
        [pscustomobject]@{ Measure = $m.Measure; Item = $m.Item; Value = $now; Previous = $prev; Change = $(if ($null -ne $prev) { [math]::Round($now - $prev, 1) }) }
    }
}

# Free space on each drive now ($Drives, from Get-DiskSpace) and the change since it was last recorded
# ($Before: disk-space.csv rows from before this run).
function Get-DriveChanges($Drives, $Before) {
    foreach ($d in @($Drives)) {
        $last = @($Before | Where-Object { $_.Drive -eq $d.Drive } | Sort-Object Run | Select-Object -Last 1)
        $free = [double]$d.FreeGB; $size = [double]$d.SizeGB
        [pscustomobject]@{
            Title   = Get-DriveTitle $d
            FreeGB  = $free
            SizeGB  = $size
            Percent = $(if ($size) { [math]::Round(100 * $free / $size) })
            Change  = $(if ($last.Count) { [math]::Round($free - [double]$last[0].FreeGB, 1) })
            Since   = $(if ($last.Count) { $last[0].Run })
        }
    }
}

# "+1.5", "-2", or "no change".
function Format-Change($Value) {
    if ($null -eq $Value) { return '' }
    if ($Value -eq 0) { 'no change' } elseif ($Value -gt 0) { "+$Value" } else { "$Value" }
}

# The lines of a step's output that need a look: warnings and errors (not ones known to be harmless).
function Get-OutputHighlights([string[]]$Lines) {
    @($Lines | Where-Object { $_ -match '(?i)(^|[\s:])(warn(ing)?|error|failed)\b' -and -not (Test-IgnoredWarning $_) } | Select-Object -First 30)
}

# "3 days", "5 hours", "20 minutes".
function Format-Span([timespan]$Span) {
    if ($Span.TotalDays -ge 1) { "$([math]::Floor($Span.TotalDays)) day$(if ($Span.TotalDays -ge 2) { 's' })" }
    elseif ($Span.TotalHours -ge 1) { "$([math]::Floor($Span.TotalHours)) hour$(if ($Span.TotalHours -ge 2) { 's' })" }
    else { "$([math]::Round($Span.TotalMinutes)) minutes" }
}

# Writes the HTML report of this run and returns its path.
# $Info: Warnings (settings, checks before the run, free space trend), Suggestions, Restart, Slow,
# Usual, Changes; and for the sections further down Drives and DrivesBefore (free space now and
# before), Grown (folders that grew), Measured and TrendsBefore (measurements now and before),
# CleanupSizes (what the Disk cleanup step cleans and the space it takes up, from Get-CleanupSizes).
function Write-RunReport([hashtable]$Info) {
    $dir = Join-Path (Join-Path $Run.LogRoot 'Report') $Run.Month
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $path = Join-Path $dir "$($Run.Started.ToString('yyyy-MM-dd_HHmmss')).html"
    $runId = $Run.Started.ToString('yyyy-MM-dd HH:mm')
    $finished = Get-Date
    # Links to other runs' reports, from this one (two folders down from update-logs).
    $reports = Get-ReportLinks
    $up = '../../'

    $failed = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' })
    $total = [math]::Round((($Run.Minutes.Values | Measure-Object -Sum).Sum), 1)
    $output = if ($Run.Output) { $Run.Output } else { @{} }
    $names = @($Run.Results.Keys)
    $nav = [ordered]@{ steps = 'Steps' }
    $b = @()

    if ($Info.Restart) {
        $why = @($Info.RestartReasons | Where-Object { $_ })
        $b += '<div class="box red"><strong>Restart required</strong> to finish installing updates.' +
              $(if ($why.Count) { '<ul>' + (($why | ForEach-Object { "<li>$(ConvertTo-HtmlText $_)</li>" }) -join '') + '</ul>' }) + '</div>'
    }
    foreach ($w in @($Info.Warnings)) { $b += "<div class=`"box`">$(ConvertTo-HtmlText $w)</div>" }
    if ($Info.Health) {
        $hClass = if ($Info.Health.Score -ge 85) { 'box green' } elseif ($Info.Health.Score -ge 60) { 'box' } else { 'box red' }
        $b += "<div class=`"$hClass`"><strong>Health $($Info.Health.Score)/100</strong>: " +
              ((@($Info.Health.Parts) | ForEach-Object { "$(ConvertTo-HtmlText $_.Name) $($_.Points)/$($_.Of)$(if ($_.Why) { ' (' + (ConvertTo-HtmlText $_.Why) + ')' })" }) -join ', ') + '</div>'
    }

    # What got better or worse since the run before.
    $cmp = Compare-WithPreviousRun @(Get-RunHistory) $runId
    if ($cmp.Worse.Count -or $cmp.Better.Count) {
        $prevName = ConvertTo-HtmlText $cmp.Previous
        if ($reports[$cmp.Previous]) { $prevName = "<a href=`"$up$($reports[$cmp.Previous])`">$prevName</a>" }
        $class = if (@($cmp.Worse | Where-Object { (Get-StatusClass $_.Status) -eq 'fail' }).Count) { 'box red' } elseif ($cmp.Worse.Count) { 'box' } else { 'box green' }
        $parts = @()
        if ($cmp.Worse.Count) { $parts += 'worse: ' + (($cmp.Worse | ForEach-Object { "$(ConvertTo-HtmlText $_.Step) <span class=`"$(Get-StatusClass $_.Status)`">($(ConvertTo-HtmlText $_.Status))</span>" }) -join ', ') }
        if ($cmp.Better.Count) { $parts += 'better: ' + (($cmp.Better | ForEach-Object { "$(ConvertTo-HtmlText $_.Step) <span class=`"ok`">($(ConvertTo-HtmlText $_.Status))</span>" }) -join ', ') }
        $b += "<div class=`"$class`"><strong>Since the last run</strong> ($prevName): $($parts -join '; ').</div>"
    }

    $b += '<h2 id="steps">Steps</h2>'
    $b += '<table><thead><tr><th>Step</th><th>Result</th><th>Minutes</th><th>Usually</th><th>Note</th><th>Log</th></tr></thead><tbody>'
    $slowNames = @($Info.Slow | ForEach-Object Step)
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = $names[$i]
        $status = $Run.Results[$name]
        $usual = $Info.Usual[$name]
        $mins = "$($Run.Minutes[$name])$(if ($slowNames -contains $name) { ' <span class="warn" title="more than twice as long as usual">(slow)</span>' })"
        $log = Join-Path (Join-Path (Join-Path $Run.LogRoot $name) $Run.Month) "$($Run.Today).log"
        # The step's name jumps to its output further down.
        $title = ConvertTo-HtmlText $name
        if (@($output[$name]).Count) { $title = "<a href=`"#out-$i`">$title</a>" }
        $b += "<tr><td>$title</td><td class=`"$(Get-StatusClass $status)`">$(ConvertTo-HtmlText $status)</td>" +
              "<td class=`"num`">$mins</td><td class=`"num`">$(if ($null -ne $usual) { $usual })</td>" +
              "<td>$(ConvertTo-HtmlText $Run.Notes[$name])</td><td><a href=`"$(([Uri]$log).AbsoluteUri)`">log</a></td></tr>"
    }
    $b += '</tbody></table>'

    if ($null -ne $Info.Changes) {
        $changes = @($Info.Changes)
        $nav['changes'] = 'What changed'
        $b += "<h2 id=`"changes`">What changed ($($changes.Count))</h2>"
        if (-not $changes.Count) { $b += '<p>No installed app or package changed version.</p>' }
        else {
            $b += '<p class="sub">If an update broke something, the last column puts back the version from before: <strong>Go back</strong> opens the menu''s window for it with the app picked (your browser asks first; nothing changes until you press Go back there), or run the command in a terminal.</p>'
            $runId = $Run.Started.ToString('yyyy-MM-dd HH:mm')
            $b += '<table><thead><tr><th>Where</th><th>Name</th><th>Before</th><th>After</th><th>What''s new</th><th>To go back</th></tr></thead><tbody>'
            foreach ($c in $changes) {
                $undo = Get-UndoCommand $c
                $undoCell = if ($undo) { '<a href="' + (ConvertTo-HtmlText (Get-UndoLink $runId $c.Name)) + '">Go back</a> <code>' + (ConvertTo-HtmlText $undo) + '</code>' } else { '' }
                $notesLink = if ($c.PSObject.Properties['Notes'] -and $c.Notes) { '<a href="' + (ConvertTo-HtmlText $c.Notes) + '">release notes</a>' } else { '' }
                $b += "<tr><td>$(ConvertTo-HtmlText $c.List)</td><td>$(ConvertTo-HtmlText $c.Name)</td>" +
                      "<td>$(if ($c.Before) { ConvertTo-HtmlText $c.Before } else { '<em>new</em>' })</td>" +
                      "<td>$(if ($c.After) { ConvertTo-HtmlText $c.After } else { '<em>removed</em>' })</td>" +
                      "<td>$notesLink</td>" +
                      "<td>$undoCell</td></tr>"
            }
            $b += '</tbody></table>'
        }
    }

    # Each step's last output lines; the ones that warned or failed are open, with the lines to look at first.
    if (@($names | Where-Object { @($output[$_]).Count }).Count) {
        $nav['output'] = 'Output'
        $b += '<h2 id="output">Step output</h2>'
        $b += "<p class=`"sub`">The last lines each step printed. Steps that warned or failed are open. Everything is in each step's log.</p>"
        for ($i = 0; $i -lt $names.Count; $i++) {
            $name = $names[$i]
            $lines = @($output[$name])
            if (-not $lines.Count) { continue }
            $class = Get-StatusClass $Run.Results[$name]
            $look = @(Get-OutputHighlights $lines)
            $b += "<details id=`"out-$i`"$(if ($class -ne 'ok') { ' open' })><summary><span class=`"$class`">$(ConvertTo-HtmlText $name)</span>" +
                  " <span class=`"sub`">$($lines.Count) lines$(if ($look.Count) { ", $($look.Count) to look at" })</span></summary>"
            if ($look.Count) { $b += "<pre class=`"look`">$(ConvertTo-HtmlText ($look -join "`n"))</pre>" }
            $b += "<pre>$(ConvertTo-HtmlText (@($lines | Select-Object -Last 40) -join "`n"))</pre></details>"
        }
    }

    # Measurements the steps took (drive wear and temperature, battery, startup time, crashes).
    $measures = @(Get-MeasurementChanges $Info.Measured $Info.TrendsBefore)
    if ($measures.Count) {
        $nav['measurements'] = 'Measurements'
        $b += '<h2 id="measurements">Measurements</h2>'
        $b += '<table><thead><tr><th>What</th><th>Of</th><th>Now</th><th>Last time</th><th>Change</th></tr></thead><tbody>'
        foreach ($m in $measures) {
            $b += "<tr><td>$(ConvertTo-HtmlText $m.Measure)</td><td>$(ConvertTo-HtmlText $m.Item)</td><td class=`"num`">$($m.Value)</td>" +
                  "<td class=`"num`">$($m.Previous)</td><td class=`"num`">$(Format-Change $m.Change)</td></tr>"
        }
        $b += '</tbody></table>'
    }

    # Free space on each drive, and the folders that grew most.
    $drives = @(Get-DriveChanges $Info.Drives $Info.DrivesBefore)
    if ($drives.Count) {
        $nav['disk'] = 'Disk space'
        $b += '<h2 id="disk">Disk space</h2>'
        $b += '<table><thead><tr><th>Drive</th><th>Free GB</th><th>Of GB</th><th>Free %</th><th>Change since last run</th></tr></thead><tbody>'
        foreach ($d in $drives) {
            $low = $null -ne $d.Percent -and $d.Percent -lt 10
            $b += "<tr><td>$(ConvertTo-HtmlText $d.Title)</td><td class=`"num$(if ($low) { ' fail' })`">$($d.FreeGB)</td><td class=`"num`">$($d.SizeGB)</td>" +
                  "<td class=`"num`">$($d.Percent)</td><td class=`"num`" title=`"since $(ConvertTo-HtmlText $d.Since)`">$(Format-Change $d.Change)</td></tr>"
        }
        $b += '</tbody></table>'
        $grown = @($Info.Grown | Where-Object { $_ })
        if ($grown.Count) {
            $b += '<p>Folders that grew since the last scan:</p><ul>'
            foreach ($g in $grown) { $b += "<li>$(ConvertTo-HtmlText $g.Path) <strong>+$([math]::Round([double]$g.Bytes / 1GB, 1)) GB</strong></li>" }
            $b += '</ul>'
        }
    }
    # What the Disk cleanup step cleans, and how much space it takes up after this run.
    $cleanable = @($Info.CleanupSizes | Where-Object { $_ })
    if ($cleanable.Count) {
        if (-not $nav.Contains('disk')) { $nav['disk'] = 'Disk space'; $b += '<h2 id="disk">Disk space</h2>' }
        $b += "<h3 id=`"cleanup`">What the cleanup cleans</h3><p>$(ConvertTo-HtmlText (Format-CleanupTotal $cleanable))</p>"
        $b += '<table><thead><tr><th>What</th><th>Takes up</th><th>The cleanup would free</th></tr></thead><tbody>'
        foreach ($c in $cleanable) {
            $b += "<tr><td>$(ConvertTo-HtmlText $c.Name)</td><td class=`"num`">$(Format-Size $c.Bytes)</td><td class=`"num`">$(Format-Size $c.Freeable)</td></tr>"
        }
        $cleanTotal = ($cleanable | Measure-Object Bytes -Sum).Sum; $cleanFree = ($cleanable | Measure-Object Freeable -Sum).Sum
        $b += "<tr><th>Total</th><th class=`"num`">$(Format-Size $cleanTotal)</th><th class=`"num`">$(Format-Size $cleanFree)</th></tr></tbody></table>"
        $b += '<p class="sub">Temp files, downloads and crash dumps go once they are older than TempFileAgeDays, Recycle Bin items once ' +
              'deleted more than RecycleBinAgeDays ago. Old Windows components are cleaned too, but not counted here.</p>'
    }

    $skipped = if ($Run.Skipped) { $Run.Skipped } else { @{} }
    if ($skipped.Count) {
        $nav['skipped'] = 'Not run'
        $b += "<h2 id=`"skipped`">Not run ($($skipped.Count))</h2>"
        $b += '<table><thead><tr><th>Step</th><th>Why</th></tr></thead><tbody>'
        foreach ($k in $skipped.Keys) { $b += "<tr><td>$(ConvertTo-HtmlText $k)</td><td>$(ConvertTo-HtmlText $skipped[$k])</td></tr>" }
        $b += '</tbody></table>'
    }

    if (@($Info.Suggestions).Count) {
        $nav['suggestions'] = 'Could also be updated'
        $b += '<h2 id="suggestions">Could also be updated</h2><p>No step updates these yet. Ready-made steps are in the <code>suggested-steps</code> folder.</p><ul>'
        foreach ($s in $Info.Suggestions) { $b += "<li>$(ConvertTo-HtmlText $s.Name)$(if ($s.Note) { " - $(ConvertTo-HtmlText $s.Note)" })</li>" }
        $b += '</ul>'
    }

    # About the run and the PC.
    $nav['details'] = 'Run details'
    $ctx = Get-RunContext
    $chosen = @()
    if (@($Run.Only).Count) { $chosen += "only those matching $(@($Run.Only) -join ', ')" }
    if (@($Run.Skip).Count) { $chosen += "skipping those matching $(@($Run.Skip) -join ', ')" }
    $details = [ordered]@{
        'Started'      = $Run.Started.ToString('yyyy-MM-dd HH:mm:ss')
        'Finished'     = "$($finished.ToString('yyyy-MM-dd HH:mm:ss')) (took $(Format-Span ($finished - $Run.Started)))"
        'Started by'   = $(if ($Run.Unattended) { 'the schedule' } else { 'hand' })
        'Steps'        = "$($names.Count) ran$(if ($skipped.Count) { ", $($skipped.Count) not run" })$(if ($chosen.Count) { "; $($chosen -join '; ')" })"
        'Computer'     = $env:COMPUTERNAME
        'Windows'      = $ctx.Windows
        'Last started' = $(if ($ctx.LastBoot) { "$($ctx.LastBoot.ToString('yyyy-MM-dd HH:mm')) ($(Format-Span ($finished - $ctx.LastBoot)) ago)" })
        'PowerShell'   = "$($PSVersionTable.PSVersion)"
    }
    $b += '<h2 id="details">Run details</h2><table class="facts"><tbody>'
    foreach ($k in $details.Keys) { if ($details[$k]) { $b += "<tr><th>$k</th><td>$(ConvertTo-HtmlText $details[$k])</td></tr>" } }
    $b += '</tbody></table>'

    # The previous run's report and all runs.
    $links = @("<a href=`"$up" + 'History.html">All runs</a>')
    if ($cmp.Previous -and $reports[$cmp.Previous]) { $links = @("<a href=`"$up$($reports[$cmp.Previous])`">Previous run ($(ConvertTo-HtmlText $cmp.Previous))</a>") + $links }

    $h = @("<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><title>Update run $runId</title>$ReportStyle</head><body>")
    $h += '<nav class="top"><a class="home" href="#">Update run</a>' + (($nav.Keys | ForEach-Object { "<a href=`"#$_`">$($nav[$_])</a>" }) -join '') +
          "<a href=`"$up" + 'History.html">All runs</a></nav>'
    $h += "<h1>Update run - $($Run.Started.ToString('dddd d MMMM yyyy, HH:mm'))</h1>"
    $h += "<p class=`"sub`">$($Run.Results.Count) steps, $total min on $(ConvertTo-HtmlText $env:COMPUTERNAME). " +
          $(if ($failed.Count) { "<span class=`"fail`">$($failed.Count) failed.</span>" } else { '<span class="ok">Nothing failed.</span>' }) + '</p>'
    $h += $b
    $h += "<p class=`"sub`">$($links -join ' &middot; ')</p>$OpenDetailsScript</body></html>"
    Set-Content -LiteralPath $path -Value $h -Encoding UTF8
    $path
}

# The rest, by topic (lib\report).
. (Join-Path $PSScriptRoot 'report\Changes.ps1')
. (Join-Path $PSScriptRoot 'report\HistoryPage.ps1')
. (Join-Path $PSScriptRoot 'report\SupportBundle.ps1')
. (Join-Path $PSScriptRoot 'report\Monthly.ps1')
. (Join-Path $PSScriptRoot 'report\Dashboard.ps1')
