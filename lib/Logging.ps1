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
    $old = @(Get-ChildItem -LiteralPath $Run.LogRoot -Directory -ErrorAction SilentlyContinue |
        Get-ChildItem -Directory |
        Where-Object { $_.Name -match '^\d{4}-\d{2}$' -and $_.Name -lt $keepFrom })
    if ($old.Count) {
        $old | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Deleted $($old.Count) log folder(s) from before $keepFrom."
    }
}

function Start-RunTranscript {
    $dir = Join-Path (Join-Path $Run.LogRoot 'Full run') $Run.Month
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Start-Transcript -Path (Join-Path $dir "$(Get-Date -Format 'yyyy-MM-dd_HHmmss').log") | Out-Null
}

function Stop-RunTranscript { try { Stop-Transcript | Out-Null } catch { } }

function Get-StatusColor([string]$Status) {
    if ($Status -eq 'OK') { 'Green' } elseif ($Status -like 'OK*') { 'Yellow' } else { 'Red' }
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

    foreach ($w in @($Info.Warnings)) {
        Write-Host ""
        Write-Host $w -ForegroundColor Yellow
        Write-Log $log "WARNING (before the run): $w"
    }

    if ($Info.Restart) {
        Write-Host ""
        Write-Host "Restart required to finish installing updates." -ForegroundColor Yellow
        Write-Log $log "RESTART REQUIRED"
    }

    foreach ($s in @($Info.Slow)) {
        $line = "$($s.Step) took $($s.Minutes) min - usually about $([math]::Round($s.Usual, 1)) min."
        Write-Host ""
        Write-Host $line -ForegroundColor Yellow
        Write-Log $log "SLOW: $line"
    }

    if (@($Info.Suggestions).Count) {
        $names = ($Info.Suggestions | ForEach-Object { $_.Name }) -join ', '
        Write-Host ""
        Write-Host "Could also be updated (no step yet): $names" -ForegroundColor Yellow
        Write-Host "Ready-made steps are in the suggested-steps folder - see its README.md." -ForegroundColor Yellow
        Write-Log $log "Suggested new steps: $names"
    }
    if ($Info.ReportPath) { Write-Log $log "Report: $($Info.ReportPath)" }
    Write-Log $log ""

    if ($Notify) {
        $failed = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' })
        $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
        $title = if ($failed.Count) { "Updates finished - $($failed.Count) failed" } else { 'Updates finished' }
        $body  = if ($failed.Count) { "Failed: $($failed -join ', ')." } else { 'Everything is up to date.' }
        if ($warned.Count) { $body += " Warnings: $($warned -join ', ')." }
        if ($Info.Restart) { $body += ' Restart required.' }
        if (@($Info.NewSuggestions).Count) {
            $body += " New: $(($Info.NewSuggestions | ForEach-Object { $_.Name }) -join ', ') can be added as a step (see suggested-steps folder)."
        }
        Show-Toast $title $body $Info.ReportPath
    }
}