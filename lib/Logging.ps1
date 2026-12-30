# Log files and the end-of-run summary.
# Layout: update-logs\<step>\<yyyy-MM>\<yyyy-MM-dd>.log (appended to by every run that day),
#         update-logs\Full run\<yyyy-MM>\<date>_<time>.log (one transcript per run),
#         update-logs\Summary\<yyyy-MM>\<yyyy-MM-dd>.log.
# Uses $Run (created in update.ps1) for LogRoot, Month, Today, Results and Notes.

function Get-LogFile([string]$Name) {
    $dir = Join-Path (Join-Path $Run.LogRoot $Name) $Run.Month
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Join-Path $dir "$($Run.Today).log"
}

function Write-Log([string]$Path, [string]$Text) {
    Add-Content -Path $Path -Value $Text -Encoding UTF8
}

# Deletes month folders older than LogRetentionMonths.
function Remove-OldLogs([int]$KeepMonths) {
    $keepFrom = (Get-Date).AddMonths(-$KeepMonths).ToString('yyyy-MM')
    # Not through links (this runs as administrator), and not what another calendar named (the year 2569).
    $real = { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    $near = { param($name) [math]::Abs([int]$name.Substring(0, 4) - (Get-Date).Year) -le 50 }
    $folders = @(Get-ChildItem -LiteralPath $Run.LogRoot -Directory -ErrorAction SilentlyContinue | Where-Object $real)
    $old = @($folders | Get-ChildItem -Directory | Where-Object $real |
        Where-Object { $_.Name -match '^\d{4}-\d{2}$' -and $_.Name -lt $keepFrom -and (& $near $_.Name) })
    # Months zipped by Compress-OldLogs.
    $old += @($folders | Get-ChildItem -File -Filter '*.zip' |
        Where-Object { $_.BaseName -match '^\d{4}-\d{2}$' -and $_.BaseName -lt $keepFrom -and (& $near $_.BaseName) })
    if ($old.Count) {
        $old | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Deleted $($old.Count) log folder(s) from before $keepFrom."
    }
}

# Zips the log month folders (<folder>\<yyyy-MM>\) of months more than $AfterMonths months ago
# into <folder>\<yyyy-MM>.zip, then removes the folder once the zip holds every file. Only folders
# of logs (.log and .txt files): reports, app lists, backups and state stay as they are. Returns the
# folders zipped ("Full run\2026-09").
function Compress-OldLogs([string]$LogRoot, [int]$AfterMonths, [datetime]$Now = (Get-Date)) {
    if ($AfterMonths -le 0) { return }
    $before = $Now.AddMonths(1 - $AfterMonths).ToString('yyyy-MM')
    $keep = 'Report', 'App lists', 'Driver backups', 'state', 'Monthly', 'Support', 'Cleanup records'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    foreach ($folder in @(Get-ChildItem -LiteralPath $LogRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $keep -notcontains $_.Name -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })) {
        foreach ($month in @(Get-ChildItem -LiteralPath $folder.FullName -Directory | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -match '^\d{4}-\d{2}$' -and $_.Name -lt $before })) {
            $files = @(Get-ChildItem -LiteralPath $month.FullName -Recurse -File)
            if (-not $files.Count -or @($files | Where-Object { $_.Extension -notin '.log', '.txt' }).Count) { continue }
            $zip = Join-Path $folder.FullName "$($month.Name).zip"
            try {
                if (Test-Path -LiteralPath $zip) { Compress-Archive -Path (Join-Path $month.FullName '*') -DestinationPath $zip -Update -ErrorAction Stop }
                else { Compress-Archive -Path (Join-Path $month.FullName '*') -DestinationPath $zip -ErrorAction Stop }
                $archive = [IO.Compression.ZipFile]::OpenRead($zip)
                try { $names = @($archive.Entries | ForEach-Object { $_.Name }) } finally { $archive.Dispose() }
                if (@($files | Where-Object { $names -notcontains $_.Name }).Count) { continue }
                Remove-Item -LiteralPath $month.FullName -Recurse -Force -ErrorAction Stop
                "$($folder.Name)\$($month.Name)"
            } catch { Write-Warning "Couldn't zip the logs in $($month.FullName): $_" }
        }
    }
}

# Log folders of steps that are gone: 'pip' was the one pip step before each Python got its own
# ("pip (Python 3.12)", ...). Removed with what's in them; returns the names removed.
function Remove-RetiredLogs([string]$LogRoot = $Run.LogRoot) {
    # Not through a link: any program can put one there, and this deletes as administrator.
    foreach ($p in $LogRoot, (Split-Path $LogRoot)) { if ((Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue).Attributes -band [IO.FileAttributes]::ReparsePoint) { return } }
    foreach ($name in 'pip') {
        $dir = Join-Path $LogRoot $name
        if (Test-Path -LiteralPath $dir) {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
            if (-not (Test-Path -LiteralPath $dir)) { $name }
        }
    }
}

# The dashboard page runs wrote before the dashboard was only in the menu (Home).
function Remove-RetiredPage([string]$LogRoot = $Run.LogRoot) {
    Remove-Item -LiteralPath (Join-Path $LogRoot 'Dashboard.html') -Force -ErrorAction SilentlyContinue
}

# ----- A run's progress (for the menu and the tray), and stopping a run -----

function Get-ProgressPath([string]$LogRoot = $Run.LogRoot) { Join-Path $LogRoot 'state\progress.json' }
function Get-StopRequestPath([string]$LogRoot = $Run.LogRoot) { Join-Path $LogRoot 'state\stop-requested' }

# Records the step that's running: its name, its number and how many steps the run has.
function Set-RunProgress([string]$Step, [int]$Number, [int]$Total) {
    $path = Get-ProgressPath
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    [ordered]@{ Run = $Run.Started.ToString('s'); Step = $Step; Number = $Number; Total = $Total; StepStarted = (Get-Date).ToString('s') } |
        ConvertTo-Json | Set-Content -LiteralPath $path -Encoding UTF8
}

# At the start and the end of a run: no progress, and no request to stop left over.
function Clear-RunProgress { Remove-Item -LiteralPath (Get-ProgressPath) -Force -ErrorAction SilentlyContinue; Clear-StopRequest }

# A request to stop left from before (a run cut off right after "Stop the run") would stop every
# step of the next run at once, a check run's too.
function Clear-StopRequest { Remove-Item -LiteralPath (Get-StopRequestPath) -Force -ErrorAction SilentlyContinue }

# The progress of the run going on (Step, Number, Total, StepStarted), or $null.
function Get-RunProgress([string]$LogRoot) {
    $path = Get-ProgressPath $LogRoot
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { Get-Content -LiteralPath $path -Raw | ConvertFrom-Json } catch { $null }
}

# "step 5 of 26, winget apps (2 min so far)"
function Format-RunProgress($Progress, [datetime]$Now = (Get-Date)) {
    $mins = [math]::Floor(($Now - [datetime]$Progress.StepStarted).TotalMinutes)
    "step $($Progress.Number) of $($Progress.Total), $($Progress.Step) ($(if ($mins -lt 1) { 'just started' } else { "$mins min so far" }))"
}

# ----- A run as its window shows it (lib\RunWindow.ps1) -----

# state\run-view.json: Run, Process (its id), Kind ('run' or 'check'), Phase (what it does outside the steps), Log
# (the transcript), Steps (each Name, State: 'waiting', 'running', 'skipped' or its result, Note), and at the end
# Done, Outcome ('', 'stopped', 'cancelled', 'broken'), Messages, Report, Restart, Health. It stays until the next run.
function Get-RunViewPath([string]$LogRoot = $Run.LogRoot) { Join-Path $LogRoot 'state\run-view.json' }

function Start-RunView([string]$Kind, [string]$Phase) {
    $Run.View = [ordered]@{ Run = $Run.Started.ToString('s'); Process = $PID; Kind = $Kind; Phase = $Phase; Log = "$($Run.Transcript)"; Steps = @()
                            Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
    Save-RunView
}

# Changes some of it; without a view (the tests, a step by itself) nothing happens.
function Set-RunView([hashtable]$Values) {
    if (-not $Run.View) { return }
    foreach ($k in $Values.Keys) { $Run.View[$k] = $Values[$k] }
    Save-RunView
}
function Set-RunViewSteps([string[]]$Names) { Set-RunView @{ Steps = @(foreach ($n in $Names) { [ordered]@{ Name = $n; State = 'waiting'; Note = '' } }) } }
function Set-RunViewStep([string]$Name, [string]$State, [string]$Note = '') {
    if (-not $Run.View) { return }
    $step = @($Run.View.Steps | Where-Object { $_.Name -eq $Name })[0]
    # One that wasn't expected to run (an earlier step installed its tool); one that's skipped needn't be shown.
    if (-not $step) { if ($State -eq 'skipped') { return }; $step = [ordered]@{ Name = $Name }; $Run.View.Steps = @($Run.View.Steps) + $step }
    $step.State = $State; $step.Note = $Note
    Save-RunView
}

# The window may be reading it: tried a few times. Never fails the run.
function Save-RunView {
    foreach ($try in 1..5) {
        try {
            $path = Get-RunViewPath
            [void][IO.Directory]::CreateDirectory((Split-Path $path))
            Write-FileSafely $path @(ConvertTo-Json $Run.View -Depth 4 -Compress)
            return
        } catch { Start-Sleep -Milliseconds 40 }
    }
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

# What a run leaves behind when it's cut off: a run that ends in any normal way (finished, stopped
# by you, failed, Ctrl+C) clears its progress, so progress found when the next run starts means the
# PC lost power or the run was ended from outside (the task's time limit, a killed window).
# $Progress is that leftover (Get-RunProgress); returns the sentence for the next run's report.
function Get-InterruptedRunWarning($Progress) {
    $when = ([datetime]$Progress.Run).ToString('yyyy-MM-dd HH:mm')
    $since = ([datetime]$Progress.StepStarted).ToString('HH:mm')
    "The run of $when was cut off at step $($Progress.Number) of $($Progress.Total), $($Progress.Step) (started $since): the PC lost power or was switched off, or the run was ended from outside (the task's time limit, a closed or killed window). What that step was doing may be half done: run it again."
}

# Asks the run going on to stop (the menu's and the tray's "Stop the run"): the step running now is
# stopped and the rest don't run.
function Request-RunStop([string]$LogRoot) {
    $path = Get-StopRequestPath $LogRoot
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    Set-Content -LiteralPath $path -Value (Get-Date).ToString('s')
}
function Test-StopRequested { Test-Path -LiteralPath (Get-StopRequestPath) }

# Waits this long, but not after "Stop the run". Returns whether that was asked for.
function Wait-UnlessStopped([int]$Seconds) {
    $end = (Get-Date).AddSeconds($Seconds)
    for ($i = 0; $i * 2 -lt $Seconds -and (Get-Date) -lt $end; $i++) {
        if (Test-StopRequested) { return $true }
        Start-Sleep -Seconds ([math]::Min(2, $Seconds - $i * 2))
    }
    Test-StopRequested
}

# ----- Clearing all runs (the menu's "Clear all runs and history") -----

# Kept: the driver backups, what the checks compare with next time (state\: security, startup apps,
# folder sizes) and the suggestions already shown.
$KeptLogItems = @('Driver backups', 'state', 'suggestions-seen.txt')

# What clearing removes: everything else in the logs folder (reports, History.html, history.csv,
# trends.csv, disk-space.csv, step logs, full-run transcripts, app lists).
function Get-RunDataItems([string]$LogRoot) {
    if (-not (Test-Path -LiteralPath $LogRoot)) { return @() }
    @(Get-ChildItem -LiteralPath $LogRoot -Force | Where-Object { $KeptLogItems -notcontains $_.Name })
}

# Bytes in those items.
function Get-RunDataSize($Items) {
    $sum = 0
    foreach ($i in @($Items)) {
        if ($i.PSIsContainer) { $sum += (Get-ChildItem -LiteralPath $i.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
        else { $sum += $i.Length }
    }
    [double]$sum
}

# Moves the items to the Recycle Bin, so they can be restored from there. Returns how many it
# couldn't move (a file in use).
function Clear-RunData($Items) {
    $failed = 0
    foreach ($i in @($Items)) { try { Remove-FileToRecycleBin $i.FullName } catch { $failed++ } }
    $failed
}

function Start-RunTranscript {
    $dir = Join-Path (Join-Path $Run.LogRoot 'Full run') $Run.Month
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $Run.Transcript = Join-Path $dir "$(Get-Date -Format 'yyyy-MM-dd_HHmmss').log"
    Start-Transcript -Path $Run.Transcript | Out-Null
}

function Stop-RunTranscript { try { Stop-Transcript | Out-Null } catch { } }

function Get-StatusColor([string]$Status) {
    if ($Status -eq 'OK') { 'Green' } elseif ($Status -like 'OK*') { 'Yellow' } else { 'Red' }
}

# Prints and logs the result of update.cmd -Check, and shows a notification listing what has updates.
# $Unchecked: steps that would run but have no way to check without updating.
function Write-CheckSummary([bool]$Notify, $Unchecked = @()) {
    $log = Get-LogFile 'Summary'
    Write-Log $log "===== Check finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') (nothing installed) ====="
    Write-Host ""
    Write-Host "=== Updates available (nothing was installed) ===" -ForegroundColor Cyan
    foreach ($name in $Run.Results.Keys) {
        $status = $Run.Results[$name]
        $text = if ($status -like 'OK*') { $Run.Notes[$name] } else { $status }
        $line = ("{0,-24} {1}" -f $name, $text).TrimEnd()
        $color = if ($status -notlike 'OK*') { 'Red' } elseif ($text -match 'available') { 'Yellow' } else { 'Green' }
        Write-Host $line -ForegroundColor $color
        Write-Log $log $line
    }
    if (@($Unchecked).Count) {
        $line = "Can't check without updating: $((@($Unchecked) | ForEach-Object { $_.Name }) -join ', ')"
        Write-Host ""
        Write-Host $line -ForegroundColor DarkGray
        Write-Log $log $line
    }
    Write-Log $log ""

    if ($Notify) {
        $have = @($Run.Results.Keys | Where-Object { $Run.Notes[$_] -match 'available' })
        $body = if ($have.Count) { ($have | ForEach-Object { "${_}: $($Run.Notes[$_])" }) -join '; ' } else { 'Everything checked is up to date.' }
        Show-Toast 'Update check finished' $body
    }
}

# Records a run that was cancelled before any step ran.
function Write-CancelledRun([string[]]$Problems, [bool]$Notify) {
    $log = Get-LogFile 'Summary'
    Write-Log $log "===== Run cancelled $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ====="
    Write-Host ""
    foreach ($p in $Problems) { Write-Host $p -ForegroundColor Red; Write-Log $log $p }
    Write-Log $log ""
    if ($Notify) { Show-Toast 'Updates not started' ($Problems -join ' ') }
}

# The steps that failed by themselves: not the one that "Stop the run" cut off.
function Get-FailedSteps { @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' -and $Run.Results[$_] -notlike '*stopped by you*' }) }

# What a stopped run says instead of how it went.
function Get-StoppedText {
    $n = @($Run.Skipped.Values | Where-Object { $_ -eq 'stopped by you' }).Count + @($Run.Results.Values | Where-Object { $_ -like '*stopped by you*' }).Count
    "Stopped by you: $(Format-Count $n 'step') not finished. What was updated stays."
}

# Prints and logs the summary table, warnings, the restart check, slow steps and step suggestions,
# and shows the notification (clicking it opens the HTML report).
# $Info: Warnings, Suggestions (everything found without a step), NewSuggestions (not reported
# before), Restart, Slow, ReportPath.
function Write-RunSummary([bool]$Notify, [hashtable]$Info) {
    $log = Get-LogFile 'Summary'
    Write-Log $log "===== Run finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ====="
    Write-Host ""
    Write-Host "=== Summary ===" -ForegroundColor Cyan
    foreach ($name in $Run.Results.Keys) {
        $status = $Run.Results[$name]
        $line = ("{0,-24} {1,-15} {2,5} min  {3}" -f $name, $status, $Run.Minutes[$name], $Run.Notes[$name]).TrimEnd()
        Write-Host $line -ForegroundColor (Get-StatusColor $status)
        Write-Log $log $line
    }

    if ($Info.Health) {
        $line = Format-HealthScore $Info.Health
        Write-Host ""
        Write-Host $line -ForegroundColor $(if ($Info.Health.Score -ge 85) { 'Green' } elseif ($Info.Health.Score -ge 60) { 'Yellow' } else { 'Red' })
        Write-Log $log $line
    }

    foreach ($w in @($Info.Warnings)) {
        Write-Host ""
        Write-Host $w -ForegroundColor Yellow
        Write-Log $log "WARNING: $w"
    }

    if ($Info.Restart) {
        Write-Host ""
        Write-Host "Restart required to finish installing updates." -ForegroundColor Yellow
        Write-Log $log "RESTART REQUIRED"
        foreach ($r in @($Info.RestartReasons)) { Write-Host "  - $r" -ForegroundColor Yellow; Write-Log $log "  - $r" }
    }

    foreach ($s in @($Info.Slow)) {
        $line = "$($s.Step) took $($s.Minutes) min - usually about $([math]::Round($s.Usual, 1)) min."
        Write-Host ""
        Write-Host $line -ForegroundColor Yellow
        Write-Log $log "SLOW: $line"
    }

    $changes = @($Info.Changes)
    if ($changes.Count) {
        Write-Host ""
        Write-Host "What changed ($($changes.Count)):" -ForegroundColor Cyan
        Write-Log $log "What changed:"
        foreach ($c in $changes) {
            $line = "  {0,-20} {1}: {2} -> {3}" -f $c.List, $c.Name, $(if ($c.Before) { $c.Before } else { '(new)' }), $(if ($c.After) { $c.After } else { '(removed)' })
            Write-Log $log $line
        }
        $changes | Select-Object -First 20 | ForEach-Object {
            Write-Host ("  {0,-20} {1}: {2} -> {3}" -f $_.List, $_.Name, $(if ($_.Before) { $_.Before } else { '(new)' }), $(if ($_.After) { $_.After } else { '(removed)' }))
        }
        if ($changes.Count -gt 20) { Write-Host "  ... and $($changes.Count - 20) more (see the report)." }
    }

    if (@($Info.Suggestions).Count) {
        $names = ($Info.Suggestions | ForEach-Object { $_.Name }) -join ', '
        Write-Host ""
        Write-Host "Could also be updated: $names" -ForegroundColor Yellow
        Write-Host "Switch them on in Update Windows: Update > Extra steps." -ForegroundColor Yellow
        Write-Log $log "Suggested new steps: $names"
    }
    if ($Info.ReportPath) { Write-Log $log "Report: $($Info.ReportPath)" }
    Write-Log $log ""

    if ($Notify) {
        $failed = @(Get-FailedSteps)
        $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
        $title = if ($Run.Stopped) { 'Updates stopped' } elseif ($failed.Count) { "Updates finished - $($failed.Count) failed" } else { 'Updates finished' }
        $body  = (@($(if ($Run.Stopped) { Get-StoppedText }) + '', $(if ($failed.Count) { "Failed: $($failed -join ', ')." } elseif (-not $Run.Stopped) { 'Everything is up to date.' })) | Where-Object { $_ }) -join ' '
        if ($warned.Count) { $body += " Warnings: $($warned -join ', ')." }
        if ($changes.Count) { $body += " $($changes.Count) app/package change(s)." }
        if ($Info.Restart) {
            $body += if ("$($Run.Settings.RestartWhenNeeded)" -eq 'auto' -and -not $Run.Stopped) { " Restarting in $($Run.Settings.RestartDelayMinutes) min (cancel: shutdown /a)." } else { ' Restart required.' }
        }
        if (@($Info.NewSuggestions).Count) {
            $body += " New: $(($Info.NewSuggestions | ForEach-Object { $_.Name }) -join ', ') can be updated too: switch it on under Update > Extra steps."
        }
        Show-Toast $title $body $Info.ReportPath
    }
}