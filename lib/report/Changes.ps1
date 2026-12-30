# Reports (loaded by lib\Report.ps1). Release notes and what changed between runs: the app lists saved before and after.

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
# The report's "Go back" link for app $Name changed in run $RunId: update-windows:undo?run=...&name=...
# (Register-LinkHandler makes Windows open the undo window for it).
function Get-UndoLink([string]$RunId, [string]$Name) {
    "update-windows:undo?run=$([Uri]::EscapeDataString($RunId))&name=$([Uri]::EscapeDataString($Name))"
}

# What an update-windows: link asks for: @{ Action = 'undo'; Run; Name }, @{ Action = 'dashboard' }
# (the health alert's), or $null for anything else. Links can come from any web page, so only these
# two windows can be asked for, the undo one only with a run and a name that look right; neither
# changes anything until you press a button in it.
function ConvertFrom-UpdateLink([string]$Url) {
    if ($Url -match '^update-windows:(//)?dashboard/?$') { return @{ Action = 'dashboard' } }
    if ($Url -notmatch '^update-windows:(//)?undo/?\?(.+)$') { return $null }
    $values = @{}
    foreach ($pair in $Matches[2] -split '&') {
        $k, $v = $pair -split '=', 2
        if ($k -and $null -ne $v) { $values[$k.ToLower()] = [Uri]::UnescapeDataString(($v -replace '\+', ' ')) }
    }
    $run = "$($values['run'])"; $name = "$($values['name'])"
    if ($run -notmatch '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$') { return $null }
    if (-not $name -or $name.Length -gt 200 -or $name -match '[\x00-\x1f]') { return $null }
    @{ Action = 'undo'; Run = $run; Name = $name }
}

function Get-UndoCommand($Change) {
    $n = "$($Change.Name)"; $v = "$($Change.Before)"
    if (-not $v -or $v -eq 'Unknown') { return $null }
    # They go into a command: only what names and versions are made of.
    if (-not (Test-PackageText $n $v)) { return $null }
    switch -Regex ("$($Change.List)") {
        '^winget$'                { "winget install --id $n --version $v --exact --force" }
        '^npm$'                   { "npm install -g $n@$v" }
        '^pip \(Python (\d+\.\d+t?(-\w+)?)\)\z' { "py -$($Matches[1]) -m pip install `"$n==$v`"" }
        '^VS Code extensions$'    { "code --install-extension $n@$v --force" }
        '^Chocolatey$'            { "choco install $n --version $v --allow-downgrade -y" }
        # The newest one installed is the one used: it has to go.
        '^PowerShell modules$'    {
            $a = "$($Change.After)"
            "Install-Module $n -RequiredVersion $v -Force -ErrorAction Stop$(if ($a -and (Test-PackageText $n $a)) { "; Uninstall-Module $n -RequiredVersion $a -Force -ErrorAction Stop" })"
        }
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
    $rows = @(Join-RenamedPrograms @(Compare-AppListFiles $BeforeDir $AfterDir))
    $elsewhere = @{}
    foreach ($r in $rows) { if ($r.List -ne 'Programs' -and $r.Before -and $r.After) { $elsewhere["$($r.Before)|$($r.After)"] = $true } }
    $rows | Where-Object { -not ($_.List -eq 'Programs' -and $_.Before -and $_.After -and $elsewhere["$($_.Before)|$($_.After)"]) }
}

# A program with its version in its name shows as one removed and one added: those two as one update, when there is
# exactly one of each.
function Join-RenamedPrograms($Rows) {
    $gone = @{}; $new = @{}
    foreach ($r in @($Rows | Where-Object { $_.List -eq 'Programs' -and [bool]$_.Before -ne [bool]$_.After })) {
        $k = Hide-NameVersion $r.Name
        if ($k -eq $r.Name) { continue }
        $to = if ($r.Before) { $gone } else { $new }
        $to[$k] = @($to[$k] | Where-Object { $_ }) + $r
    }
    foreach ($r in @($Rows)) {
        $k = Hide-NameVersion $r.Name
        if ($r.List -ne 'Programs' -or @($gone[$k]).Count -ne 1 -or @($new[$k]).Count -ne 1 -or -not $gone[$k] -or -not $new[$k] -or ($r -ne $gone[$k][0] -and $r -ne $new[$k][0])) { $r; continue }
        if ($r -eq $new[$k][0]) { [pscustomobject]@{ List = 'Programs'; Name = $r.Name; Before = $gone[$k][0].Before; After = $r.After } }
    }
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
