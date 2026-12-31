# What the program's windows (C#) read and say was first written in PowerShell. These parts of it are kept to compare with:
# the tests give both the same files. (TestSetup.ps1 loads this.)

# Asks the run going on to stop (the menu's and the tray's "Stop the run"): the step running now is
# stopped and the rest don't run.
function Request-RunStop([string]$LogRoot) {
    $path = Get-StopRequestPath $LogRoot
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    Set-Content -LiteralPath $path -Value (Get-Date).ToString('s')
}

# What the run going on (or the last one) wrote, or $null.
function Get-RunView([string]$LogRoot) {
    $path = Get-RunViewPath $LogRoot
    if (-not [IO.File]::Exists($path)) { return $null }
    try {
        $file = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
        try { $text = (New-Object IO.StreamReader $file, ([Text.Encoding]::UTF8)).ReadToEnd() } finally { $file.Dispose() }
        $text | ConvertFrom-Json
    } catch { $null }
}

# "step 5 of 26, winget apps (2 min so far)"
function Format-RunProgress($Progress, [datetime]$Now = (Get-Date)) {
    $mins = [math]::Floor(($Now - [datetime]$Progress.StepStarted).TotalMinutes)
    "step $($Progress.Number) of $($Progress.Total), $($Progress.Step) ($(if ($mins -lt 1) { 'just started' } else { "$mins min so far" }))"
}

# For the windows' and the tray icon's timers: an error there would show .NET's error box and stop
# the window (or the tray icon) from working. They catch it and write it here instead:
# update-logs\window-errors.log, with where it happened. Never fails itself.
function Write-WindowError([string]$Where, $ErrorRecord) {
    try {
        $text = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Where`: $ErrorRecord`r`n$($ErrorRecord.ScriptStackTrace)`r`n$($ErrorRecord.InvocationInfo.PositionMessage)`r`n`r`n"
        [void][IO.Directory]::CreateDirectory($Run.LogRoot)
        [IO.File]::AppendAllText([IO.Path]::Combine($Run.LogRoot, 'window-errors.log'), $text, [Text.Encoding]::UTF8)
    } catch { }
}

# The script a command runs in: what it prints goes to $Log as it comes, and errors count (exit code 1).
function New-CommandScript([string]$Command, [string]$Log) {
    @"
`$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
`$log = New-Object IO.StreamWriter '$($Log -replace "'", "''")', `$false, (New-Object Text.UTF8Encoding `$false)
`$log.AutoFlush = `$true
`$bad = `$false; `$part = ''; `$global:LASTEXITCODE = 0
try {
    & {
$Command
    } *>&1 | ForEach-Object {
        if (`$_ -is [Management.Automation.ErrorRecord]) {
            if ("`$(`$_.FullyQualifiedErrorId)" -notlike 'NativeCommandError*') { `$bad = `$true }
            "`$(`$_.Exception.Message)"
        } elseif (`$_ -is [Management.Automation.InformationRecord] -and `$_.MessageData -is [Management.Automation.HostInformationMessage]) {
            # Write-Host -NoNewline: what comes next is on the same line.
            `$part += "`$(`$_.MessageData.Message)"
            if (-not `$_.MessageData.NoNewLine) { `$part; `$part = '' }
        } else { `$_ }
    } | Out-String -Stream -Width 220 | ForEach-Object { `$log.WriteLine("`$_".TrimEnd()) }
} catch { `$bad = `$true; `$log.WriteLine("`$_") }
if (`$part) { `$log.WriteLine(`$part) }
if (`$LASTEXITCODE) { `$bad = `$true; `$log.WriteLine("(It ended with code `$LASTEXITCODE.)") }
`$log.Dispose()
exit [int]`$bad
"@
}

# Starts update.ps1 with $Options in a hidden PowerShell; returns the process.
function Start-HiddenRun([string]$Root, [string[]]$Options) {
    $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" -Windowed $(ConvertTo-OptionText $Options)".TrimEnd()
    [void]$p.Handle   # keeps its exit code readable
    $p
}

# What the dashboard shows: Health (the saved score, or $null), Fresh (a score worked out now from
# the history and today's free space), LastRun ('yyyy-MM-dd HH:mm' or $null), LastResult ("all
# OK", "2 with warnings", ...), Problems (@{ Step; Status; Note } of steps whose last result wasn't OK),
# Drives (Get-DiskSpace), NotChecked (Get-UncheckedAreas).
function Get-DashboardData([string]$LogRoot, $History, $Drives, [hashtable]$Settings) {
    $mine = @(Get-LastRunRows $History)
    $last = if ($mine.Count) { $mine[0].Run }
    $failed = 0; $warned = 0
    foreach ($r in $mine) { if ("$($r.Status)" -like 'FAILED*') { $failed++ }; if ("$($r.Status)" -like '*warnings*') { $warned++ } }
    $newest = Get-NewestStepRows $History
    $latest = Get-LatestStatuses $newest.Values
    @{
        Health     = Get-SavedHealthScore $LogRoot
        Fresh      = Get-HealthScore $latest @($Drives) $Settings
        LastRun    = $last
        LastResult = if (-not $last) { 'no runs yet' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'all OK' }
        Problems   = @(foreach ($step in @($latest.Keys | Sort-Object)) {
                         if ($latest[$step] -ne 'OK') { [pscustomobject]@{ Step = $step; Status = $latest[$step]; Note = "$($newest[$step].Note)" } } })
        Drives     = @($Drives)
        NotChecked = @(Get-UncheckedAreas $latest $Settings)
    }
}

# The kind of device in words (Windows' own names of driver classes); others as they are.
function Format-DriverClass([string]$Class) {
    $words = @{ Display = 'Graphics'; Net = 'Network'; MEDIA = 'Sound'; HIDClass = 'Input'; USB = 'USB'; System = 'Motherboard' }
    if ($words[$Class]) { $words[$Class] } else { $Class }
}

# Where a startup app is set, in words (Get-StartupApps' Where).
function Format-StartupWhere([string]$Where) {
    $who = if ($Where -like '*all users*') { 'Everyone' } elseif ($Where -like '*(you)*') { 'Only you' } else { return $Where }
    if ($Where -like 'Startup folder*') { "$who (Startup folder)" } else { $who }
}

# What a step's newest log says to do about its warnings: the first one, and how many more there are.
# '' when it has none.
function Get-StepAdvice([string]$LogRoot, [string]$Step) {
    try {
        $log = Get-ChildItem -LiteralPath (Join-Path $LogRoot $Step) -Recurse -Filter '*.log' -File -ErrorAction Stop | Sort-Object Name | Select-Object -Last 1
        if (-not $log) { return '' }
        $warnings = @()
        foreach ($line in Get-Content -LiteralPath $log.FullName -Tail 1000 -Encoding UTF8) {
            if ($line -like '===== Run started*') { $warnings = @() } elseif ($line -match '^WARNING: (.+)$') { $warnings += $Matches[1].Trim() }
        }
        if (-not $warnings.Count) { return '' }
        $first = $warnings[0]
        if ($first.Length -gt 220) { $first = $first.Substring(0, 220) -replace '\s+\S*$', '...' }
        "$first$(if ($warnings.Count -gt 1) { " (And $($warnings.Count - 1) more, in its log.)" })"
    } catch { '' }
}

# The newest run report, or $null.
function Get-LastReportPath([string]$LogRoot) {
    $dir = Join-Path $LogRoot 'Report'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.html' -File | Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
}

# Something about the version to say on Home, or $null: @{ Kind; Title; Help }. 'waiting': a downloaded version
# that didn't get installed. 'updated': this version is new since the last time.
function Get-VersionNotice([string]$Root) {
    $now = Get-AppVersion $Root
    if (-not $now -or (Test-FirstStart $Root)) { return $null }
    $file = Get-WaitingUpdate $Root
    # Not while it's being installed, or a run that installs it at its end is going on.
    if ($file -and -not (Get-Process -Name "$([IO.Path]::GetFileNameWithoutExtension($file))*" -ErrorAction SilentlyContinue) -and -not (Test-RunInProgress)) {
        $new = [IO.Path]::GetFileNameWithoutExtension($file) -replace '^UpdateWindows-Setup-'
        return @{ Kind = 'waiting'; Title = "Version $new of Update Windows was not installed"; Help = "You still have version $now, and it works. Try again now, or the next full run does." }
    }
    # Written by the first page, which a PC used before 1.2.0 may only have.
    $seen = ''
    foreach ($f in (Get-SeenVersionPath $Root), (Get-FirstStartMark $Root)) { if (Test-Path -LiteralPath $f) { $seen = "$(Get-Content -LiteralPath $f -TotalCount 1)".Trim(); break } }
    if ($seen -ne $now) { @{ Kind = 'updated'; Title = "This is version $now of Update Windows"; Help = 'It changed since you last looked.' } }
}

# This version's news was seen, or isn't wanted.
function Set-VersionSeen([string]$Root) {
    $file = Get-SeenVersionPath $Root
    New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
    Set-Content -LiteralPath $file -Value (Get-AppVersion $Root) -Encoding UTF8
}

# The lines of a log that contain $Filter (case ignored; all of them without one).
function Select-LogLines([string[]]$Lines, [string]$Filter) {
    if (-not "$Filter".Trim()) { return @($Lines) }
    $f = $Filter.Trim()
    @($Lines | Where-Object { "$_".IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
}

# "Driver backups: 3, 9.3 GB (the newest from 2026-11-30)." from that file; $null when there are none.
function Get-DriverBackupsText([string]$LogRoot) {
    try { $s = Get-Content -LiteralPath (Join-Path $LogRoot 'state\driver-backups.json') -Raw -ErrorAction Stop | ConvertFrom-Json } catch { return $null }
    if (-not $s.Count) { return $null }
    "Driver backups: $($s.Count), $(Format-Size $s.Bytes) (the newest from $("$($s.Newest)".Substring(0, [math]::Min(10, "$($s.Newest)".Length))))."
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

# The time of a run's text, also with the dot some regions wrote ('2026-12-28 17.27'); $null when it isn't one.
function ConvertTo-RunTime([string]$Text) {
    $time = [datetime]::MinValue
    $plain = $Text -replace '^(\d{4}-\d\d-\d\d \d\d)\D(\d\d)', '$1:$2'
    if ([datetime]::TryParse($plain, [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$time)) { $time }
}

# The areas none of whose checks ran lately ($Statuses: Get-LatestStatuses), except those left out in the settings.
function Get-UncheckedAreas($Statuses, [hashtable]$Settings) {
    @(foreach ($a in $HealthAreas) {
        if (@($a.Steps | Where-Object { $Statuses[$_] }).Count) { continue }
        if (@($a.Steps | Where-Object { $s = $_; -not @(@($Settings.DisabledSteps) | Where-Object { $_ -and $s -like $_ }).Count }).Count) { $a.Name }
    })
}

# True until the page has been answered, or a run has been made.
function Test-FirstStart([string]$Root) {
    -not (Test-Path -LiteralPath (Get-FirstStartMark $Root)) -and -not (Test-Path -LiteralPath (Join-Path (Get-DataFolder $Root) 'update-logs\history.csv'))
}

function Get-SeenVersionPath([string]$Root) { Join-Path (Get-DataFolder $Root) 'update-logs\state\seen-version.txt' }
