# Run history and HTML reports.
#   update-logs\history.csv                       one row per step per run (kept for LogRetentionMonths)
#   update-logs\Report\<yyyy-MM>\<date>_<time>.html  the report of one run (the notification opens it)
#   update-logs\History.html                      every run in one table, to spot steps getting slower
# Uses $Run (created in update.ps1) for LogRoot, Started, Results, Notes, Minutes and Settings.

function Get-HistoryPath { Join-Path $Run.LogRoot 'history.csv' }

# A run's time as the logs hold it, the same whatever the region Windows is set to: '2026-12-28 17:27'.
function Format-RunTime([datetime]$When, [string]$Format = 'yyyy-MM-dd HH:mm') { $When.ToString($Format, [Globalization.CultureInfo]::InvariantCulture) }

# The time of a run's text, also with the dot some regions wrote ('2026-12-28 17.27'); $null when it isn't one.
function ConvertTo-RunTime([string]$Text) {
    $time = [datetime]::MinValue
    $plain = $Text -replace '^(\d{4}-\d\d-\d\d \d\d)\D(\d\d)', '$1:$2'
    if ([datetime]::TryParse($plain, [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$time)) { $time }
}

# Rows of a csv in the logs; times and minutes that an earlier version wrote the region's way
# ('17.27', '1,5') are put right, and so are dates that Excel rewrote ('27/12/2026 03:00'). A row without a time is left out.
function Repair-RunRows($Rows) {
    # (Looked at quickly first: thousands of rows, nearly all of them fine.)
    foreach ($r in $Rows) {
        $when = [string]$r.Run
        if (($when.Length -ne 16 -or $when[13] -ne ':') -and $when -match '^(\d{4}-\d\d-\d\d \d\d)[^\d:](\d\d)$') { $r.Run = "$($Matches[1]):$($Matches[2])" }
        $when = [string]$r.Run
        if ($when.Length -ne 16 -or $when[4] -ne '-' -or $when[13] -ne ':') {
            $time = [datetime]::MinValue
            if (-not [datetime]::TryParse($when, [Globalization.CultureInfo]::CurrentCulture, 'None', [ref]$time) -and
                -not [datetime]::TryParse($when, [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$time)) { continue }
            $r.Run = Format-RunTime $time
        }
        $minutes = [string]$r.Minutes
        if ($minutes -and $minutes.Contains(',')) { $minutes = $r.Minutes = $minutes.Replace(',', '.') }
        if ($minutes -and $minutes -notmatch '^\d+(\.\d+)?$') { $r.Minutes = '0' }
        $r
    }
}

function Get-RunHistory {
    $path = Get-HistoryPath
    if (Test-Path -LiteralPath $path) { @(Repair-RunRows @(Import-Csv -LiteralPath $path)) } else { @() }
}

# The rows of a csv in the logs since $KeepFrom, for writing it again; when some can't be read, a copy of the file is
# kept first (once).
function Read-RunRowsToKeep([string]$Path, [string]$KeepFrom) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $all = @(Import-Csv -LiteralPath $Path)
    $good = @(Repair-RunRows $all)
    if ($good.Count -lt $all.Count -and -not (Test-Path -LiteralPath "$Path.bad")) { Copy-Item -LiteralPath $Path -Destination "$Path.bad" -ErrorAction SilentlyContinue }
    $good | Where-Object { $_.Run -ge $KeepFrom }
}

# The rows of the newest run in $History.
function Get-LastRunRows($History) {
    $last = ''; $rows = New-Object 'Collections.Generic.List[object]'
    foreach ($r in $History) {
        if (-not $r) { continue }
        $order = [string]::CompareOrdinal($r.Run, $last)
        if ($order -gt 0) { $last = $r.Run; $rows.Clear() }
        if ($order -ge 0) { $rows.Add($r) }
    }
    $rows
}

# The newest row of each step in $History: step -> row (of two with the same time, the later one).
function Get-NewestStepRows($History) {
    $newest = @{}
    foreach ($r in $History) {
        if (-not $r) { continue }
        $name = [string]$r.Step; $was = $newest[$name]
        if (-not $was -or [string]::CompareOrdinal($r.Run, $was.Run) -ge 0) { $newest[$name] = $r }
    }
    $newest
}

# Appends this run's steps to history.csv and drops rows older than LogRetentionMonths.
function Add-RunHistory {
    $path = Get-HistoryPath
    $runId = Format-RunTime $Run.Started
    $keepFrom = Format-RunTime (Get-Date).AddMonths(-$Run.Settings.LogRetentionMonths) 'yyyy-MM-dd'
    $rows = @(Read-RunRowsToKeep $path $keepFrom)
    $rows += foreach ($name in $Run.Results.Keys) {
        [pscustomobject]@{ Run = $runId; Step = $name; Status = $Run.Results[$name]; Minutes = [Convert]::ToString($Run.Minutes[$name], [Globalization.CultureInfo]::InvariantCulture); Note = $Run.Notes[$name] }
    }
    New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
    Write-FileSafely $path @($rows | ConvertTo-Csv -NoTypeInformation)
}

function Get-Median([double[]]$Values) {
    if (-not $Values.Count) { return $null }
    $s = [double[]]$Values.Clone(); [array]::Sort($s); $m = [math]::Floor($s.Count / 2)
    if ($s.Count % 2) { $s[$m] } else { ($s[$m - 1] + $s[$m]) / 2 }
}

# Usual minutes per step: the median of its last 10 successful runs (needs $Least or more), so it follows a step that
# takes longer from some day on. Without this run, and without the times a step wasn't due.
function Get-UsualMinutes($History, [int]$Least = 3) {
    $runId = Format-RunTime $Run.Started
    $usual = @{}
    $History | Where-Object { $_.Run -ne $runId -and $_.Status -like 'OK*' -and "$($_.Note)" -notlike '*not due until*' } | Group-Object Step | ForEach-Object {
        $last = @($_.Group | Sort-Object Run | Select-Object -Last 10)
        if ($last.Count -ge $Least) { $usual[$_.Name] = Get-Median @($last | ForEach-Object { [double]$_.Minutes }) }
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
:root{color-scheme:light dark;--bg:#F3F3F3;--card:#FBFBFB;--hover:#F6F6F6;--stroke:#E5E5E5;--divider:#EBEBEB;--ctl:#FFF;--ctlstroke:#D1D1D1;--strong:#8A8A8A;--text:#1A1A1A;--text2:#5D5D5D;--accent:#005FB8;--link:#003E92;--sel:#EAEAEA;--track:#DCDCDC;--ok:#0F7B0F;--warn:#9D5D00;--bad:#C42B1C;--warnbg:#FFF4CE;--okbg:#DFF6DD;--badbg:#FDE7E9;--c1:#EB6834;--c2:#1BAF7A;--c3:#EDA100;--c4:#E87BA4;--c5:#4A3AA7}
@media screen and (prefers-color-scheme:dark){:root{--bg:#202020;--card:#2B2B2B;--hover:#323232;--stroke:#3A3A3A;--divider:#383838;--ctl:#373737;--ctlstroke:#4A4A4A;--strong:#9A9A9A;--text:#FFF;--text2:#C8C8C8;--accent:#60CDFF;--link:#99EBFF;--sel:#2F2F2F;--track:#4A4A4A;--ok:#6CCB5F;--warn:#FCE100;--bad:#FF99A4;--warnbg:#433519;--okbg:#393D1B;--badbg:#442726;--c1:#D95926;--c2:#199E70;--c3:#C98500;--c4:#D55181;--c5:#9085E9}}
*{box-sizing:border-box;margin:0;padding:0}
body{font:14px/20px "Segoe UI Variable Text","Segoe UI",system-ui,sans-serif;color:var(--text);background:var(--bg);display:grid;grid-template-columns:216px minmax(0,1fr)}
a{color:var(--link)}:focus-visible{outline:2px solid var(--text);outline-offset:2px;border-radius:4px}
nav.top{position:sticky;top:0;height:100vh;overflow-y:auto;padding:24px 8px;display:flex;flex-direction:column;gap:2px}
nav.top a{color:var(--text);text-decoration:none;padding:8px 12px;border-radius:4px}nav.top a:hover{background:var(--sel)}
nav.top a.home{font-weight:600;margin-bottom:8px}nav.top a.on{background:var(--sel);font-weight:600;box-shadow:inset 3px 0 var(--accent)}
nav.top a[href^="#"]+a:not([href^="#"]){margin-top:auto}
main{padding:24px 32px 48px 16px;min-width:0}main>*{max-width:952px}main>.full{max-width:none}
h1{font:600 28px/36px "Segoe UI Variable Display","Segoe UI",system-ui,sans-serif}h2{font-size:20px;line-height:28px;font-weight:600;margin:32px 0 8px}h3{font-size:14px;line-height:20px;font-weight:600;margin:20px 0 8px}
[id]{scroll-margin-top:16px}main>p{margin-bottom:8px}ul{padding-left:20px}
.lead,.sub{color:var(--text2)}.sub{font-size:12px;line-height:16px;font-weight:400}
.ok{color:var(--ok)}.warn{color:var(--warn)}.fail{color:var(--bad)}
svg.i{width:14px;height:14px;margin-right:8px;vertical-align:-2px;flex:none}
.card{background:var(--card);border:1px solid var(--stroke);border-radius:6px;overflow-x:auto}.card+.card{margin-top:4px}.pad{padding:14px 16px}
.box{display:flex;background:var(--warnbg);border:1px solid var(--stroke);border-radius:6px;padding:12px 16px;margin-top:8px;overflow-wrap:anywhere}.box.red{background:var(--badbg)}.box.green{background:var(--okbg)}.box>svg.i{margin:3px 12px 0 0}.box>div{min-width:0}.box ul{margin-top:4px}
.health{display:grid;grid-template-columns:auto 1fr;gap:12px 24px;padding:14px 16px;margin-top:16px}.score{font:600 40px/44px "Segoe UI Variable Display","Segoe UI",system-ui,sans-serif}.segs{display:grid;gap:4px;padding-top:8px}
.seg{min-width:0;overflow-wrap:anywhere}.seg p{margin-top:8px;font-size:12px;line-height:16px}.seg p svg.i{width:13px;height:13px;margin-right:6px}.seg .sub{padding-left:19px}
.meter{display:block;height:8px;border-radius:2px;background:var(--track);overflow:hidden}.meter u{display:block;height:8px;background:var(--accent)}.meter.ok u{background:var(--ok)}.meter.warn u{background:var(--warn)}.meter.fail u{background:var(--bad)}
table{width:100%;border-collapse:collapse}th{font-size:12px;font-weight:400;color:var(--text2);text-align:left}th,td{padding:8px 12px;border-bottom:1px solid var(--divider);vertical-align:top}td:first-child,th:first-child{padding-left:16px}tbody tr:last-child>*{border-bottom:0}tbody tr:hover{background:var(--hover)}
td{overflow-wrap:break-word}td:has(>svg.i:first-child){padding-left:34px;text-indent:-22px;min-width:120px}td:first-child:has(>svg.i:first-child){padding-left:38px}.num{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
code{font:12px/16px Consolas,monospace;overflow-wrap:anywhere}td code{display:block}
.facts{width:auto}.facts th{font-size:14px;white-space:nowrap;padding-right:32px}
.t-steps{table-layout:fixed}.t-steps col:nth-child(1){width:25%}.t-steps col:nth-child(2){width:17%}.t-steps col:nth-child(3){width:12%}.t-steps col:nth-child(4){width:9%}.t-steps col:nth-child(6){width:60px}
details{border-top:1px solid var(--divider)}details:first-child{border-top:0}summary{cursor:pointer;padding:9px 16px}summary:hover{background:var(--hover)}summary:focus-visible{outline-offset:-2px}summary .sub{margin-left:8px}
.more>summary{color:var(--text2);font-size:12px}.more[open]>summary{border-bottom:1px solid var(--divider)}table+.more{border-top:1px solid var(--divider)}table+.more thead{position:absolute;clip-path:inset(50%)}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font:12px/17px Consolas,monospace;background:var(--bg);padding:8px 12px;margin:0 16px 12px;max-height:24rem;overflow:auto;border-radius:4px}pre.look{background:var(--warnbg);margin-bottom:4px}
.rows{list-style:none;padding:0}.rows li{position:relative;padding:10px 16px 10px 44px;border-top:1px solid var(--divider);overflow-wrap:anywhere}.rows li:first-child{border-top:0}.rows li>svg.i{position:absolute;left:16px;top:13px}
.jump{display:flex;flex-wrap:wrap;gap:4px}.jump>*{background:var(--card);border:1px solid var(--stroke);border-radius:4px;padding:4px 10px;text-decoration:none;font-variant-numeric:tabular-nums}.jump a:hover{background:var(--sel)}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr));gap:8px;margin:16px 0}.tiles .card{margin:0;padding:12px 16px}.tiles b{display:block;margin-bottom:4px;font:600 24px/32px "Segoe UI Variable Display","Segoe UI",system-ui,sans-serif}
.charts{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,420px),1fr));gap:8px}.charts .card{margin:0;padding:12px 16px}.charts h3{margin:0 0 8px}
input[type=search]{width:100%;max-width:512px;height:32px;padding:0 10px;font:inherit;color:inherit;background:var(--ctl);border:1px solid var(--ctlstroke);border-bottom-color:var(--strong);border-radius:4px}#found ul{margin-top:8px}#found li{margin-bottom:4px;overflow-wrap:anywhere}
svg.plot{display:block;width:100%;max-width:640px}details>svg.plot{margin:0 16px 12px;width:calc(100% - 32px)}
.legend{display:flex;flex-wrap:wrap;gap:4px 16px;margin-bottom:8px;font-size:12px;line-height:16px}.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px;background:var(--c,var(--accent))}
.c1{--c:var(--c1)}.c2{--c:var(--c2)}.c3{--c:var(--c3)}.c4{--c:var(--c4)}.c5{--c:var(--c5)}.co{--c:var(--strong)}
.grid{stroke:var(--stroke)}.axis{fill:var(--text2);font-size:14px;paint-order:stroke;stroke:var(--card);stroke-width:3px}.series{fill:none;stroke:var(--c,var(--accent));stroke-width:2;stroke-linejoin:round}
circle.dot{fill:var(--c,var(--accent));stroke:transparent;stroke-width:8}circle.ok{fill:var(--ok)}circle.warn{fill:var(--warn);r:4px}circle.fail{fill:var(--bad);r:5px}.limit{stroke:var(--bad);stroke-dasharray:5 4}.bar{fill:var(--c,var(--accent));stroke:var(--card)}
span.dot{display:inline-block;width:6px;height:6px;margin-right:2px;border-radius:1px;background:var(--ok)}span.dot.warn{height:10px;background:var(--warn)}span.dot.fail{height:14px;background:var(--bad)}
.stick th:first-child,.stick td:first-child{position:sticky;left:0;z-index:1;background:var(--card)}
.runs{max-height:85vh;overflow:auto}.runs table{width:auto;border-collapse:separate;border-spacing:0}.runs td{padding:5px 6px;text-align:right;white-space:nowrap;font-variant-numeric:tabular-nums}.runs td:first-child{text-align:left;padding:5px 12px 5px 16px}.runs thead th{position:sticky;top:0;z-index:2;background:var(--card);vertical-align:bottom;padding:8px 6px}.runs thead th:first-child{z-index:3;padding-left:16px}.runs thead span{writing-mode:vertical-rl;transform:rotate(180deg);white-space:nowrap}
.runs .month{scroll-margin-top:220px}.runs .month th{position:static;background:var(--bg);color:var(--text);font-size:14px;font-weight:600;padding:8px 16px}
.cell-warn{background:var(--warnbg)}.cell-fail{background:var(--badbg)}.cell-warn::before{content:"! ";color:var(--warn);font-weight:600}.cell-fail::before{content:"\00D7 ";color:var(--bad);font-weight:600}
@media screen and (max-width:760px){body{display:block}nav.top{position:static;height:auto;flex-flow:row wrap;padding:12px 8px 0;gap:0}nav.top a{padding:6px 8px}nav.top a.home{width:100%;margin:0}nav.top a.on{background:none;font-weight:400;box-shadow:none}
main{padding:12px 16px 32px}h1{font-size:24px;line-height:32px}.health{grid-template-columns:1fr}.segs{grid-template-columns:1fr!important;gap:12px;padding:0}.seg{display:grid;grid-template-columns:1fr auto;gap:4px 12px}.seg b{grid-row:2;grid-column:1/3}.seg p{margin:0}.seg .sub{text-align:right;max-width:220px;padding:0}th,td{padding:8px 6px}td:has(>svg.i:first-child){min-width:0}.axis{font-size:20px}.facts th{white-space:normal;padding-right:12px}
.t-steps,.t-steps tbody,.t-changes,.t-changes tbody{display:block}.t-steps thead,.t-changes thead,.t-steps colgroup{display:none}.t-steps tr,.t-changes tr{display:block;padding:10px 16px;border-bottom:1px solid var(--divider)}.t-steps tr:last-child,.t-changes tr:last-child{border:0}.t-steps td,.t-changes td{display:inline;border:0;padding:0!important;margin-right:12px;text-align:left}.t-steps td:first-child,.t-changes td:nth-child(2){display:block;font-weight:600}.t-steps td:nth-child(5),.t-changes td:nth-child(6){display:block}.t-steps td:empty,.t-changes td:empty{display:none}.t-steps td:nth-child(3)::after{content:" min"}.t-steps td:nth-child(4)::before{content:"usually "}.t-changes td:nth-child(4)::before{content:"to "}.t-changes td:nth-child(3)::before{content:"from "}}
@media print{:root{color-scheme:light;--bg:#FFF;--card:#FFF}*{print-color-adjust:exact;-webkit-print-color-adjust:exact}body{display:block;font-size:12px;line-height:16px}nav.top,#search,#find,#found{display:none}main{padding:0}.card,.runs,pre{overflow:visible;max-height:none}tr,.box,.health,.charts .card{break-inside:avoid}h2,h3{break-after:avoid}th,td{padding:4px 8px}.charts{grid-template-columns:1fr 1fr}.runs{zoom:.45}.runs thead th,.stick th:first-child,.stick td:first-child{position:static}}
</style>
'@

# The status icons, once per page; Get-StatusIcon points at them, so the many rows stay small.
$ReportIcons = '<svg style="display:none"><symbol id="i-ok" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7" fill="currentColor"/><path d="M4.8 8.2l2.2 2.2 4.2-4.6" fill="none" stroke="var(--card)" stroke-width="1.5"/></symbol>' +
    '<symbol id="i-warn" viewBox="0 0 16 16"><path d="M8 1.8L15 14H1z" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linejoin="round"/><path d="M8 6v4M8 11.2v1.3" stroke="currentColor" stroke-width="1.4"/></symbol>' +
    '<symbol id="i-fail" viewBox="0 0 16 16"><circle cx="8" cy="8" r="7" fill="currentColor"/><path d="M5.5 5.5l5 5M10.5 5.5l-5 5" stroke="var(--card)" stroke-width="1.5"/></symbol></svg>'

# Opens a closed <details> section when a link jumps to it or into it, marks the section in view in
# the list of sections, and prints the steps that went OK too.
$OpenDetailsScript = @'
<script>
function openTarget() { var e = document.getElementById(location.hash.slice(1)), d = e; if (!e) return; while (d) { if (d.tagName === 'DETAILS') d.open = true; d = d.parentElement; } if (e.tagName === 'DETAILS') e.scrollIntoView(); }
window.addEventListener('hashchange', openTarget); openTarget();
(function () {
  var links = [].filter.call(document.querySelectorAll('nav.top a[href^="#"]:not(.home)'), function (a) { return document.getElementById(a.hash.slice(1)); }), closed = [];
  function mark() {
    var on = links[0], end = window.innerHeight + window.pageYOffset >= document.documentElement.scrollHeight - 4;
    links.forEach(function (a) { if (document.getElementById(a.hash.slice(1)).getBoundingClientRect().top < 120) on = a; });
    if (end && window.pageYOffset > 0) on = links[links.length - 1];
    links.forEach(function (a) { a.classList.toggle('on', a === on); });
  }
  window.addEventListener('scroll', mark, { passive: true }); mark();
  window.addEventListener('beforeprint', function () { closed = [].slice.call(document.querySelectorAll('details.more:not([open])')); closed.forEach(function (d) { d.open = true; }); });
  window.addEventListener('afterprint', function () { closed.forEach(function (d) { d.open = false; }); });
})();
</script>
'@

# A status icon (Get-StatusClass's ok, warn or fail). Always with a word beside it.
function Get-StatusIcon([string]$Class) { "<svg class=`"i $Class`" aria-hidden=`"true`"><use href=`"#i-$Class`"/></svg>" }

# A step's status in words: "OK", "Warnings", "Failed (exit code 1)".
function Get-StatusWord([string]$Status) { ConvertTo-HtmlText (($Status -replace '^OK \(warnings\)$', 'Warnings') -creplace '^FAILED', 'Failed') }

# The same with its icon, for a table cell.
function Get-StatusHtml([string]$Status) { "$(Get-StatusIcon (Get-StatusClass $Status))$(Get-StatusWord $Status)" }

# "1 step", "4 steps".
function Format-Count([int]$Count, [string]$One, [string]$Many = "${One}s") { "$Count $(if ($Count -eq 1) { $One } else { $Many })" }

# A message bar: $Class is '' (warning), 'red' or 'green'; $Html is already encoded.
function Get-ReportBox([string]$Class, [string]$Html) {
    $icon = switch ($Class) { 'red' { 'fail' } 'green' { 'ok' } default { 'warn' } }
    "<div class=`"$("box $Class".Trim())`">$(Get-StatusIcon $icon)<div>$Html</div></div>"
}

# The health card: the score, and a bar split into its areas, each as wide as the points it is worth
# and filled by the points it got. $Caption is encoded text under the number.
function Get-HealthCard($Health, [string]$Caption = 'health of 100') {
    $class = if ($Health.Score -ge 85) { '' } elseif ($Health.Score -ge 60) { ' warn' } else { ' fail' }
    $parts = @($Health.Parts | Where-Object { $_ })
    $segs = foreach ($p in $parts) {
        $c = if ($p.Points -ge $p.Of) { 'ok' } elseif ($p.Points -ge $p.Of / 2) { 'warn' } else { 'fail' }
        "<div class=`"seg`"><b class=`"meter $c`"><u style=`"width:$([int](100 * $p.Points / [math]::Max(1, $p.Of)))%`"></u></b><p>$(Get-StatusIcon $c)$(ConvertTo-HtmlText $p.Name)</p>" +
        "<div class=`"sub`">$($p.Points) of $($p.Of)$(if ($p.Why) { "<br>$(ConvertTo-HtmlText $p.Why)" })</div></div>"
    }
    $columns = ($parts | ForEach-Object { "$([int]$_.Of)fr" }) -join ' '
    "<div class=`"card health`" id=`"health-card`"><div><div class=`"score$class`">$($Health.Score)</div><div class=`"sub`">$Caption</div></div>" +
    "<div class=`"segs`" style=`"grid-template-columns:$columns`">$($segs -join '')</div></div>"
}

# A whole page. $Name heads the list of sections, $Sections (ordered: id -> text) and then $Links
# (ordered: address -> text) are in it; $Body is the HTML of the page itself.
function Format-ReportPage([string]$Title, [string]$Name, $Sections, $Links, [string[]]$Body) {
    $nav = (@($Sections.Keys | ForEach-Object { "<a href=`"#$_`">$($Sections[$_])</a>" }) + @($Links.Keys | ForEach-Object { "<a href=`"$_`">$($Links[$_])</a>" })) -join ''
    "<!DOCTYPE html><html lang=`"en`"><head><meta charset=`"utf-8`"><meta name=`"viewport`" content=`"width=device-width, initial-scale=1`"><title>$Title</title>$ReportStyle</head><body>$ReportIcons"
    "<nav class=`"top`"><a class=`"home`" href=`"#`">$Name</a>$nav</nav><main>"
    $Body
    "</main>$OpenDetailsScript</body></html>"
}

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
        $last = @(Select-DriveRows $Before $d | Sort-Object Run | Select-Object -Last 1)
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
    $path = Join-Path $dir "$(Format-RunTime $Run.Started 'yyyy-MM-dd_HHmmss').html"
    $runId = Format-RunTime $Run.Started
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
        $b += Get-ReportBox '' ('<strong>Restart required</strong> to finish installing updates.' +
              $(if ($why.Count) { '<ul>' + (($why | ForEach-Object { "<li>$(ConvertTo-HtmlText $_)</li>" }) -join '') + '</ul>' }))
    }
    foreach ($w in @($Info.Warnings)) { if ($w) { $b += Get-ReportBox '' (ConvertTo-HtmlText $w) } }
    if ($Info.Health) { $b += Get-HealthCard $Info.Health }

    # What got better or worse since the run before.
    $cmp = Compare-WithPreviousRun @(Get-RunHistory) $runId
    if ($cmp.Worse.Count -or $cmp.Better.Count) {
        $prevName = ConvertTo-HtmlText $cmp.Previous
        if ($reports[$cmp.Previous]) { $prevName = "<a href=`"$up$($reports[$cmp.Previous])`">$prevName</a>" }
        $class = if (@($cmp.Worse | Where-Object { (Get-StatusClass $_.Status) -eq 'fail' }).Count) { 'red' } elseif ($cmp.Worse.Count) { '' } else { 'green' }
        $parts = @()
        if ($cmp.Worse.Count) { $parts += 'worse: ' + (($cmp.Worse | ForEach-Object { "$(ConvertTo-HtmlText $_.Step) <span class=`"$(Get-StatusClass $_.Status)`">($(Get-StatusWord $_.Status))</span>" }) -join ', ') }
        if ($cmp.Better.Count) { $parts += 'better: ' + (($cmp.Better | ForEach-Object { "$(ConvertTo-HtmlText $_.Step) <span class=`"ok`">($(Get-StatusWord $_.Status))</span>" }) -join ', ') }
        $b += Get-ReportBox $class "<strong>Since the last run</strong> ($prevName): $($parts -join '; ')."
    }

    # Steps that failed or warned first, in the order they ran; the ones that went OK are folded away.
    $slowNames = @($Info.Slow | ForEach-Object Step)
    $stepRows = @{ ok = @(); warn = @(); fail = @() }
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = $names[$i]
        $status = $Run.Results[$name]
        $class = Get-StatusClass $status
        $usual = $Info.Usual[$name]
        $mins = "$($Run.Minutes[$name])$(if ($slowNames -contains $name) { ' <span class="warn" title="more than twice as long as usual">(slow)</span>' })"
        $log = Join-Path (Join-Path (Join-Path $Run.LogRoot $name) $Run.Month) "$($Run.Today).log"
        # The step's name jumps to its output further down.
        $title = ConvertTo-HtmlText $name
        if (@($output[$name]).Count) { $title = "<a href=`"#out-$i`">$title</a>" }
        $stepRows[$class] += "<tr><td>$title</td><td class=`"$class`">$(Get-StatusHtml $status)</td>" +
              "<td class=`"num`">$mins</td><td class=`"num`">$(if ($null -ne $usual) { $usual })</td>" +
              "<td>$(ConvertTo-HtmlText $Run.Notes[$name])</td><td><a href=`"$(([Uri]$log).AbsoluteUri)`">Log</a></td></tr>"
    }
    $problemRows = @($stepRows.fail) + @($stepRows.warn)
    $tableStart = '<table class="t-steps"><colgroup><col><col><col><col><col><col></colgroup><thead><tr><th>Step</th><th>Result</th><th class="num">Minutes</th><th class="num">Usually</th><th>Note</th><th>Log</th></tr></thead><tbody>'
    $b += '<h2 id="steps">Steps</h2><div class="card">'
    if ($problemRows.Count) { $b += $tableStart; $b += $problemRows; $b += '</tbody></table>' }
    if ($stepRows.ok.Count) {
        $slowOk = @($slowNames | Where-Object { $_ -and (Get-StatusClass $Run.Results[$_]) -eq 'ok' }).Count
        $b += "<details class=`"more`"$(if (-not $problemRows.Count) { ' open' })><summary>$(Format-Count $stepRows.ok.Count 'step') OK$(if ($slowOk) { ", $slowOk slower than usual" })</summary>"
        $b += $tableStart; $b += $stepRows.ok; $b += '</tbody></table></details>'
    }
    $b += '</div>'

    if ($null -ne $Info.Changes) {
        $changes = @($Info.Changes)
        $nav['changes'] = 'What changed'
        $b += "<h2 id=`"changes`">What changed ($($changes.Count))</h2>"
        if (-not $changes.Count) { $b += '<p>No installed app or package changed version.</p>' }
        else {
            $b += '<p class="sub">If an update broke something, the last column puts back the version from before: <strong>Go back</strong> opens the menu''s window for it with the app picked (your browser asks first; nothing changes until you press Go back there), or run the command in a terminal.</p>'
            $runId = Format-RunTime $Run.Started
            $b += '<div class="card"><table class="t-changes"><thead><tr><th>Where</th><th>Name</th><th>Before</th><th>After</th><th>What''s new</th><th>To go back</th></tr></thead><tbody>'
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
            $b += '</tbody></table></div>'
        }
    }

    # Each step's last output lines; the ones that warned or failed are open, with the lines to look at first.
    if (@($names | Where-Object { @($output[$_]).Count }).Count) {
        $nav['output'] = 'Output'
        $b += '<h2 id="output">Step output</h2>'
        $b += "<p class=`"sub`">The last lines each step printed. Steps that warned or failed are open. Everything is in each step's log.</p>"
        $b += '<div class="card">'
        $rank = @{ fail = 0; warn = 1; ok = 2 }
        foreach ($i in @(0..($names.Count - 1) | Sort-Object { $rank[(Get-StatusClass $Run.Results[$names[$_]])] }, { $_ })) {
            $name = $names[$i]
            $lines = @($output[$name])
            if (-not $lines.Count) { continue }
            $class = Get-StatusClass $Run.Results[$name]
            $look = @(Get-OutputHighlights $lines)
            $how = if ($class -ne 'ok') { " <span class=`"$class`">$(Get-StatusWord $Run.Results[$name])</span>" }
            $b += "<details id=`"out-$i`"$(if ($class -ne 'ok') { ' open' })><summary>$(Get-StatusIcon $class)$(ConvertTo-HtmlText $name)$how" +
                  " <span class=`"sub`">$($lines.Count) lines$(if ($look.Count) { ", $($look.Count) to look at" })</span></summary>"
            if ($look.Count) { $b += "<pre class=`"look`">$(ConvertTo-HtmlText ($look -join "`n"))</pre>" }
            $b += "<pre>$(ConvertTo-HtmlText (@($lines | Select-Object -Last 40) -join "`n"))</pre></details>"
        }
        $b += '</div>'
    }

    # Measurements the steps took (drive wear and temperature, battery, startup time, crashes).
    $measures = @(Get-MeasurementChanges $Info.Measured $Info.TrendsBefore)
    if ($measures.Count) {
        $nav['measurements'] = 'Measurements'
        $b += '<h2 id="measurements">Measurements</h2>'
        $b += '<div class="card"><table><thead><tr><th>What</th><th>Of</th><th class="num">Now</th><th class="num">Last time</th><th class="num">Change</th></tr></thead><tbody>'
        foreach ($m in $measures) {
            $b += "<tr><td>$(ConvertTo-HtmlText $m.Measure)</td><td>$(ConvertTo-HtmlText $m.Item)</td><td class=`"num`">$($m.Value)</td>" +
                  "<td class=`"num`">$($m.Previous)</td><td class=`"num`">$(Format-Change $m.Change)</td></tr>"
        }
        $b += '</tbody></table></div>'
    }

    # Free space on each drive, and the folders that grew most.
    $drives = @(Get-DriveChanges $Info.Drives $Info.DrivesBefore)
    if ($drives.Count) {
        $nav['disk'] = 'Disk space'
        $b += '<h2 id="disk">Disk space</h2>'
        $b += '<div class="card"><table><thead><tr><th>Drive</th><th class="num">Free GB</th><th class="num">Of GB</th><th class="num">Free %</th><th class="num">Change since last run</th></tr></thead><tbody>'
        foreach ($d in $drives) {
            $low = $null -ne $d.Percent -and $d.Percent -lt 10
            $b += "<tr><td>$(ConvertTo-HtmlText $d.Title)</td><td class=`"num$(if ($low) { ' fail' })`">$($d.FreeGB)</td><td class=`"num`">$($d.SizeGB)</td>" +
                  "<td class=`"num`">$($d.Percent)</td><td class=`"num`" title=`"since $(ConvertTo-HtmlText $d.Since)`">$(Format-Change $d.Change)</td></tr>"
        }
        $b += '</tbody></table></div>'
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
        $b += '<div class="card"><table><thead><tr><th>What</th><th class="num">Takes up</th><th class="num">The cleanup would free</th></tr></thead><tbody>'
        foreach ($c in $cleanable) {
            $b += "<tr><td>$(ConvertTo-HtmlText $c.Name)</td><td class=`"num`">$(Format-Size $c.Bytes)</td><td class=`"num`">$(Format-Size $c.Freeable)</td></tr>"
        }
        $cleanTotal = ($cleanable | Measure-Object Bytes -Sum).Sum; $cleanFree = ($cleanable | Measure-Object Freeable -Sum).Sum
        $b += "<tr><th>Total</th><th class=`"num`">$(Format-Size $cleanTotal)</th><th class=`"num`">$(Format-Size $cleanFree)</th></tr></tbody></table></div>"
        $b += '<p class="sub">Temp files, downloads and crash dumps go once they are older than TempFileAgeDays, Recycle Bin items once ' +
              'deleted more than RecycleBinAgeDays ago. Old Windows components are cleaned too, but not counted here.</p>'
    }

    $skipped = if ($Run.Skipped) { $Run.Skipped } else { @{} }
    if ($skipped.Count) {
        $nav['skipped'] = 'Not run'
        $b += "<h2 id=`"skipped`">Not run ($($skipped.Count))</h2>"
        $b += '<div class="card"><table><thead><tr><th>Step</th><th>Why</th></tr></thead><tbody>'
        foreach ($k in $skipped.Keys) { $b += "<tr><td>$(ConvertTo-HtmlText $k)</td><td>$(ConvertTo-HtmlText $skipped[$k])</td></tr>" }
        $b += '</tbody></table></div>'
    }

    if (@($Info.Suggestions).Count) {
        $nav['suggestions'] = 'Could also be updated'
        $b += '<h2 id="suggestions">Could also be updated</h2><p>Runs can update these too. Switch them on in Update Windows: Update, Extra steps.</p><ul>'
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
        'Update Windows' = "version $(Get-AppVersion)"
        'PowerShell'   = "$($PSVersionTable.PSVersion)"
    }
    $b += '<h2 id="details">Run details</h2><div class="card"><table class="facts"><tbody>'
    foreach ($k in $details.Keys) { if ($details[$k]) { $b += "<tr><th>$k</th><td>$(ConvertTo-HtmlText $details[$k])</td></tr>" } }
    $b += '</tbody></table></div>'

    # The previous run's report and all runs.
    $links = @("<a href=`"$up" + 'History.html">All runs</a>')
    if ($cmp.Previous -and $reports[$cmp.Previous]) { $links = @("<a href=`"$up$($reports[$cmp.Previous])`">Previous run ($(ConvertTo-HtmlText $cmp.Previous))</a>") + $links }

    $warned = @($Run.Results.Values | Where-Object { (Get-StatusClass $_) -eq 'warn' }).Count
    $headline = if ($failed.Count) { "$(Format-Count $failed.Count 'step') failed$(if ($warned) { ", $warned with warnings" })" }
                elseif ($warned) { "Nothing failed, $(Format-Count $warned 'step has' 'steps have') warnings" }
                else { 'Everything is fine, nothing failed' }
    $head = @("<h1>$headline</h1>", "<p class=`"lead`">Update run on $($Run.Started.ToString('dddd d MMMM yyyy, HH:mm')). $(Format-Count $names.Count 'step'), $total min on $(ConvertTo-HtmlText $env:COMPUTERNAME).</p>")
    $foot = "<h2>Other runs</h2><p class=`"jump`">$($links -join '')</p>"
    $h = Format-ReportPage "Update run $runId" 'Update run' $nav ([ordered]@{ "$($up)History.html" = 'All runs' }) ($head + $b + $foot)
    Set-Content -LiteralPath $path -Value $h -Encoding UTF8
    $path
}

# The rest, by topic (lib\report).
. (Get-ScriptFile (Join-Path $PSScriptRoot 'report\Changes.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'report\HistoryPage.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'report\SupportBundle.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'report\Monthly.ps1'))
