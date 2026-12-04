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
        '^winget\.json$' {
            foreach ($src in @((Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json).Sources)) {
                foreach ($pkg in @($src.Packages)) { if ($pkg.PackageIdentifier) { $list[$pkg.PackageIdentifier] = $pkg.Version } }
            }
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
        '^winget'             { 'winget' }
        default               { $FileName }
    }
}

# The command that puts back the version an app had before the run (a row of Compare-AppLists),
# or $null when there was none before or the list can't be installed at a version.
function Get-UndoCommand($Change) {
    $n = "$($Change.Name)"; $v = "$($Change.Before)"
    if (-not $v -or $v -eq 'Unknown') { return $null }
    switch -Regex ("$($Change.List)") {
        '^winget$'                { "winget install --id $n --version $v --exact --force" }
        '^npm$'                   { "npm install -g $n@$v" }
        '^pip \(Python (.+)\)$'   { "py -$($Matches[1]) -m pip install `"$n==$v`"" }
        '^VS Code extensions$'    { "code --install-extension $n@$v --force" }
        '^Chocolatey$'            { "choco install $n --version $v --allow-downgrade -y" }
        '^PowerShell modules$'    { "Install-Module $n -RequiredVersion $v -Force" }
        default                   { $null }
    }
}

# ----- Release notes of what a run updated -----

# Where to read what's new in the version a change (a row of Compare-AppLists) went to: the
# package's page for that version, or $null (removed apps, lists without such pages, winget
# packages: see Get-WingetReleaseNotes).
function Get-ReleaseNotesUrl($Change) {
    $n = [uri]::EscapeDataString("$($Change.Name)"); $v = [uri]::EscapeDataString("$($Change.After)")
    if (-not $Change.After) { return $null }
    switch -Regex ("$($Change.List)") {
        '^npm$'                 { "https://www.npmjs.com/package/$(("$($Change.Name)") -replace '[^@/A-Za-z0-9._-]', '')/v/$v" }
        '^pip \(Python .+\)$'   { "https://pypi.org/project/$n/$v/" }
        '^VS Code extensions$'  { "https://marketplace.visualstudio.com/items/$n/changelog" }
        '^Chocolatey$'          { "https://community.chocolatey.org/packages/$n/$v" }
        '^PowerShell modules$'  { "https://www.powershellgallery.com/packages/$n/$v" }
        default                 { $null }
    }
}

# The "Release Notes Url" (or else the "Homepage") in what "winget show" prints.
function ConvertFrom-WingetShow([string[]]$Lines) {
    $notes = @($Lines | Where-Object { $_ -match '^\s*Release Notes Url:\s*(https?://\S+)' } | ForEach-Object { $Matches[1] })
    if ($notes.Count) { return $notes[0] }
    $site = @($Lines | Where-Object { $_ -match '^\s*Homepage:\s*(https?://\S+)' } | ForEach-Object { $Matches[1] })
    if ($site.Count) { $site[0] } else { $null }
}

# Asks winget where the release notes of a package's version are ($null if it doesn't know).
function Get-WingetReleaseNotes([string]$Id, [string]$Version) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $null }
    $out = @(winget show --id $Id --version $Version --exact --accept-source-agreements --disable-interactivity 2>$null)
    if ($LASTEXITCODE -ne 0 -or -not $out.Count) { $out = @(winget show --id $Id --exact --accept-source-agreements --disable-interactivity 2>$null) }
    $global:LASTEXITCODE = 0
    ConvertFrom-WingetShow $out
}

# Adds Notes (a link to what's new, or $null) to each of $Changes that was updated or installed.
# winget is asked (at most $MaxLookups times); what it said is kept in update-logs\state\
# release-notes.json, so the same version isn't looked up twice.
function Add-ReleaseNotesLinks($Changes, [string]$LogRoot = $Run.LogRoot, [int]$MaxLookups = 25) {
    $file = Join-Path $LogRoot 'state\release-notes.json'
    $cache = [ordered]@{}
    if (Test-Path -LiteralPath $file) {
        try { (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $cache[$_.Name] = $_.Value } } catch { }
    }
    $asked = 0; $changed = $false
    foreach ($c in @($Changes)) {
        $url = Get-ReleaseNotesUrl $c
        if (-not $url -and $c.After -and $c.List -eq 'winget') {
            $key = "$($c.Name)@$($c.After)"
            if ($cache.Contains($key)) { $url = $cache[$key] }
            elseif ($asked -lt $MaxLookups) {
                $asked++
                $url = Get-WingetReleaseNotes $c.Name $c.After
                $cache[$key] = $url; $changed = $true
            }
        }
        $c | Add-Member -NotePropertyName Notes -NotePropertyValue $url -Force
    }
    if ($changed) {
        try {
            New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
            # Only the newest 500, so the file doesn't grow for ever.
            $keep = [ordered]@{}; foreach ($k in @($cache.Keys | Select-Object -Last 500)) { $keep[$k] = $cache[$k] }
            ConvertTo-Json -InputObject $keep | Set-Content -LiteralPath $file -Encoding UTF8
        } catch { }
    }
    @($Changes)
}

# The runs whose app lists were saved (update-logs\App lists\<month>\<date>_<time>\before and after),
# newest first: Run ('yyyy-MM-dd HH:mm'), Before, After (folders; After is $null when the run didn't
# get that far).
function Get-AppListRuns([string]$LogRoot) {
    @(Get-ChildItem -LiteralPath (Join-Path $LogRoot 'App lists') -Directory -ErrorAction SilentlyContinue |
        Get-ChildItem -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(\d{4}-\d{2}-\d{2})_(\d{2})(\d{2})' } |
        Sort-Object Name -Descending | ForEach-Object {
            $null = $_.Name -match '^(\d{4}-\d{2}-\d{2})_(\d{2})(\d{2})'
            $before = Join-Path $_.FullName 'before'; $after = Join-Path $_.FullName 'after'
            [pscustomobject]@{
                Run    = "$($Matches[1]) $($Matches[2]):$($Matches[3])"
                Before = $(if (Test-Path -LiteralPath $before) { $before })
                After  = $(if (Test-Path -LiteralPath $after) { $after })
            }
        })
}

# Everything that was added, removed or changed version between two app list folders.
# Lists missing from either side are skipped (e.g. a tool installed during the run). An update in
# the Programs list that another list has too (the same app updated by winget shows in both, from
# the same version to the same version) is left out: each update is listed once.
function Compare-AppLists([string]$BeforeDir, [string]$AfterDir) {
    $rows = @(Compare-AppListFiles $BeforeDir $AfterDir)
    $elsewhere = @{}
    foreach ($r in $rows) { if ($r.List -ne 'Programs' -and $r.Before -and $r.After) { $elsewhere["$($r.Before)|$($r.After)"] = $true } }
    $rows | Where-Object { -not ($_.List -eq 'Programs' -and $_.Before -and $_.After -and $elsewhere["$($_.Before)|$($_.After)"]) }
}

# What a run changed (Compare-AppLists of a Get-AppListRuns entry), kept in changes.json next to its
# before and after folders so pages that list many runs needn't compare them again.
function Get-RunAppChanges($Entry) {
    if (-not $Entry.Before -or -not $Entry.After) { return @() }
    $cache = Join-Path (Split-Path $Entry.After -Parent) 'changes.json'
    if (Test-Path -LiteralPath $cache) {
        try { return @((Get-Content -LiteralPath $cache -Raw -Encoding UTF8 | ConvertFrom-Json).Changes | Where-Object { $_ }) } catch { }
    }
    $changes = @(Compare-AppLists $Entry.Before $Entry.After)
    try { ConvertTo-Json @{ Changes = $changes } -Depth 3 -Compress | Set-Content -LiteralPath $cache -Encoding UTF8 } catch { }
    $changes
}

# One app change as a line of text: "Google Chrome 120.0 -> 121.0 (winget)", "added", "removed".
function Format-AppChange($Change) {
    $what = if ($Change.Before -and $Change.After) { "$($Change.Before) -> $($Change.After)" }
            elseif ($Change.After) { "added ($($Change.After))" } else { "removed (was $($Change.Before))" }
    "$($Change.Name) $what ($($Change.List))"
}

# What the History page's search looks through, one entry per run, newest first: Run, Report (the
# link to its report, or ''), Lines (each step's result and note, and each app it changed).
function Get-HistorySearchData($Runs, [hashtable]$Reports, $AppRuns) {
    $changesOf = @{}
    foreach ($a in @($AppRuns)) { $changesOf[$a.Run] = $a }
    foreach ($r in @($Runs)) {
        $lines = @($r.Group | ForEach-Object { "$($_.Step): $($_.Status)$(if ($_.Note) { " - $($_.Note)" })" })
        if ($changesOf[$r.Name]) { $lines += @(Get-RunAppChanges $changesOf[$r.Name] | ForEach-Object { Format-AppChange $_ }) }
        [pscustomobject]@{ Run = $r.Name; Report = "$($Reports[$r.Name])"; Lines = $lines }
    }
}

function Compare-AppListFiles([string]$BeforeDir, [string]$AfterDir) {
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
            $b += '<p class="sub">If an update broke something, the last column puts back the version from before (run it in a terminal; for winget, npm, pip and the rest).</p>'
            $b += '<table><thead><tr><th>Where</th><th>Name</th><th>Before</th><th>After</th><th>What''s new</th><th>To go back</th></tr></thead><tbody>'
            foreach ($c in $changes) {
                $undo = Get-UndoCommand $c
                $notesLink = if ($c.PSObject.Properties['Notes'] -and $c.Notes) { '<a href="' + (ConvertTo-HtmlText $c.Notes) + '">release notes</a>' } else { '' }
                $b += "<tr><td>$(ConvertTo-HtmlText $c.List)</td><td>$(ConvertTo-HtmlText $c.Name)</td>" +
                      "<td>$(if ($c.Before) { ConvertTo-HtmlText $c.Before } else { '<em>new</em>' })</td>" +
                      "<td>$(if ($c.After) { ConvertTo-HtmlText $c.After } else { '<em>removed</em>' })</td>" +
                      "<td>$notesLink</td>" +
                      "<td>$(if ($undo) { "<code>$(ConvertTo-HtmlText $undo)</code>" })</td></tr>"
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

# ----- Support bundle (update-logs\Support\support-<date>_<time>.zip) -----

# Settings whose values stay private: they're left out of the bundle, and blanked wherever a log
# has them.
function Test-PrivateSetting([string]$Name) { $Name -match 'Url$|Token|Password|Secret|Key$' }

# One zip to send to someone helping with a problem: the last run's report and transcript, the
# day's summary, the logs of the steps that failed or warned in it, history.csv, and system.txt (the
# Windows version, the PC, and the settings that differ from the defaults). Never settings.local.psd1
# or private values (Test-PrivateSetting). Returns the zip's path, or $null when there are no runs.
# The newest $Keep bundles stay; older ones go to the Recycle Bin.
function Export-SupportBundle([string]$LogRoot, [hashtable]$Settings, [datetime]$Now = (Get-Date), [int]$Keep = 5) {
    $newest = { param($dir, $filter) Get-ChildItem -LiteralPath (Join-Path $LogRoot $dir) -Recurse -File -Filter $filter -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1 }
    $history = Join-Path $LogRoot 'history.csv'
    $rows = if (Test-Path -LiteralPath $history) { @(Import-Csv -LiteralPath $history) } else { @() }
    $transcript = & $newest 'Full run' '*.log'
    if (-not $rows.Count -and -not $transcript) { return $null }

    $files = [ordered]@{}   # name in the zip -> file
    if ($transcript) { $files["Full run - $($transcript.Name)"] = $transcript.FullName }
    $report = & $newest 'Report' '*.html'
    if ($report) { $files["Report - $($report.Name)"] = $report.FullName }
    $summary = & $newest 'Summary' '*.log'
    if ($summary) { $files["Summary - $($summary.Name)"] = $summary.FullName }
    if ($rows.Count) {
        $files['history.csv'] = $history
        # The logs of the last run's steps that didn't go well (each step logs to one file a day).
        $lastRun = ($rows | Sort-Object Run | Select-Object -Last 1).Run
        $day = $lastRun.Substring(0, 10)
        foreach ($r in @($rows | Where-Object { $_.Run -eq $lastRun -and (Get-StatusClass $_.Status) -ne 'ok' })) {
            $log = Join-Path $LogRoot "$($r.Step)\$($day.Substring(0, 7))\$day.log"
            if (Test-Path -LiteralPath $log) { $files["Step - $($r.Step) - $day.log"] = $log }
        }
    }

    # Private values, to blank wherever they turn up.
    $private = @($Settings.Keys | Where-Object { (Test-PrivateSetting $_) -and "$($Settings[$_])".Length -ge 4 } | ForEach-Object { "$($Settings[$_])" })
    $stage = Join-Path ([IO.Path]::GetTempPath()) "update-windows-support-$PID-$(Get-Random)"
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    try {
        foreach ($name in $files.Keys) {
            $text = [IO.File]::ReadAllText($files[$name])
            foreach ($p in $private) { $text = $text.Replace($p, '(private - left out)') }
            [IO.File]::WriteAllText((Join-Path $stage ($name -replace '[\\/:*?"<>|]', '_')), $text, (New-Object Text.UTF8Encoding($true)))
        }

        $info = @("Support bundle made $($Now.ToString('yyyy-MM-dd HH:mm'))", '')
        $ctx = Get-RunContext
        $info += "Windows: $($ctx.Windows)"
        if ($ctx.LastBoot) { $info += "Last started: $($ctx.LastBoot.ToString('yyyy-MM-dd HH:mm'))" }
        $pc = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($pc) { $info += "PC: $($pc.Manufacturer) $($pc.Model), $([math]::Round($pc.TotalPhysicalMemory / 1GB)) GB memory" }
        $info += "PowerShell: $($PSVersionTable.PSVersion)"
        $info += '', 'Settings that differ from the defaults (private ones left out):'
        $defaults = Get-DefaultSettings
        $changed = @($Settings.Keys | Sort-Object | Where-Object { -not (Test-PrivateSetting $_) -and (ConvertTo-SettingText $Settings[$_]) -ne (ConvertTo-SettingText $defaults[$_]) })
        $info += if ($changed.Count) { $changed | ForEach-Object { "  $_ = $(ConvertTo-SettingText $Settings[$_])" } } else { '  none' }
        $info += '', 'In this bundle:'
        $info += @($files.Keys | ForEach-Object { "  $_" })
        Set-Content -LiteralPath (Join-Path $stage 'system.txt') -Value $info -Encoding UTF8

        $dir = Join-Path $LogRoot 'Support'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $zip = Join-Path $dir "support-$($Now.ToString('yyyy-MM-dd_HHmm')).zip"
        Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -Force
        @(Get-ChildItem -LiteralPath $dir -Filter 'support-*.zip' -File | Sort-Object Name -Descending | Select-Object -Skip $Keep) |
            ForEach-Object { Remove-FileToRecycleBin $_.FullName }
        $zip
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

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
