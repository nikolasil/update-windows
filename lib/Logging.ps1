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

# Prints and logs the summary table, the restart check and step suggestions, and shows the
# notification. $Suggestions: everything found without a step; $NewSuggestions: the ones not reported before.
function Write-RunSummary([bool]$Notify, $Suggestions = @(), $NewSuggestions = @()) {
    $log = Get-LogFile 'Summary'
    Write-Log $log "===== Run finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ====="
    Write-Host ""
    Write-Host "=== Summary ===" -ForegroundColor Cyan
    foreach ($name in $Run.Results.Keys) {
        $status = $Run.Results[$name]
        $line = ("{0,-24} {1,-15} {2}" -f $name, $status, $Run.Notes[$name]).TrimEnd()
        Write-Host $line -ForegroundColor (Get-StatusColor $status)
        Write-Log $log $line
    }

    $restart = Test-RestartPending
    if ($restart) {
        Write-Host ""
        Write-Host "Restart required to finish installing updates." -ForegroundColor Yellow
        Write-Log $log "RESTART REQUIRED"
    }

    if ($Suggestions.Count) {
        $names = ($Suggestions | ForEach-Object { $_.Name }) -join ', '
        Write-Host ""
        Write-Host "Could also be updated (no step yet): $names" -ForegroundColor Yellow
        Write-Host "Ready-made steps are in the suggested-steps folder - see its README.md." -ForegroundColor Yellow
        Write-Log $log "Suggested new steps: $names"
    }
    Write-Log $log ""

    if ($Notify) {
        $failed = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' })
        $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
        $title = if ($failed.Count) { "Updates finished - $($failed.Count) failed" } else { 'Updates finished' }
        $body  = if ($failed.Count) { "Failed: $($failed -join ', ')." } else { 'Everything is up to date.' }
        if ($warned.Count) { $body += " Warnings: $($warned -join ', ')." }
        if ($restart) { $body += ' Restart required.' }
        if ($NewSuggestions.Count) {
            $body += " New: $(($NewSuggestions | ForEach-Object { $_.Name }) -join ', ') can be added as a step (see suggested-steps folder)."
        }
        Show-Toast $title $body
    }
}
