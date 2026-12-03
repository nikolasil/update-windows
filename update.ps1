# Keeps this PC up to date. Run via update.cmd (double-click).
#
# Options (pass them to update.cmd or update.ps1):
#   -Only winget,pip      run only the steps whose names contain one of these words
#   -Skip "Disk cleanup"  skip the steps whose names contain one of these words
#   -List                 show the steps and whether each would run, without running anything
#   -History              open the page with every past run (update-logs\History.html)
#   -Unattended           never wait for Enter (for Task Scheduler and other unattended runs)
#
# The steps themselves live in steps\ (one file each, run in file-name order); see README.md.
# Settings are in settings.psd1.

param(
    [string[]]$Only,
    [string[]]$Skip,
    [switch]$List,
    [switch]$History,
    [switch]$Unattended
)

. (Join-Path $PSScriptRoot 'lib\StepHelpers.ps1')
. (Join-Path $PSScriptRoot 'lib\Session.ps1')
. (Join-Path $PSScriptRoot 'lib\Logging.ps1')
. (Join-Path $PSScriptRoot 'lib\Runner.ps1')
. (Join-Path $PSScriptRoot 'lib\Discovery.ps1')
. (Join-Path $PSScriptRoot 'lib\Report.ps1')

if ($History) {
    $page = Join-Path $PSScriptRoot 'update-logs\History.html'
    if (Test-Path -LiteralPath $page) { Start-Process $page } else { Write-Host 'No runs recorded yet.' }
    exit
}

# Relaunch as administrator once, so installers don't each ask for admin rights.
if (-not $List -and -not (Test-IsAdmin)) {
    Restart-Elevated $PSCommandPath $Only $Skip -Unattended:$Unattended
    exit
}

# Shared state for this run; the lib\ functions read and update it.
$Run = @{
    LogRoot    = Join-Path $PSScriptRoot 'update-logs'
    Started    = Get-Date
    Today      = Get-Date -Format 'yyyy-MM-dd'
    Month      = Get-Date -Format 'yyyy-MM'
    Settings   = Read-Settings (Join-Path $PSScriptRoot 'settings.psd1')
    Only       = Split-StepPatterns $Only
    Skip       = Split-StepPatterns $Skip
    Unattended = [bool]$Unattended
    Results    = [ordered]@{}   # step name -> 'OK', 'OK (warnings)' or 'FAILED (...)'
    Notes      = @{}            # step name -> short note on what changed
    Minutes    = @{}            # step name -> how long it took
}
$Settings = $Run.Settings   # for the steps' When conditions
$LogRoot  = $Run.LogRoot

$steps = @(Get-StepDefinitions (Join-Path $PSScriptRoot 'steps'))

if ($List) {
    Show-StepList $steps
    $suggestions = @(Find-StepSuggestions $steps)
    if ($suggestions.Count) {
        Write-Host ""
        Write-Host "Found on this PC but not updated yet (a run drafts steps for them in suggested-steps\):"
        $suggestions | ForEach-Object { Write-Host "  $($_.Name)" -ForegroundColor Yellow }
    }
    exit
}

if (-not (Enter-SingleRun)) {
    Write-Host 'Another update run is already in progress. Let it finish first.' -ForegroundColor Yellow
    Wait-ForUser 'Press Enter to close'
    exit 1
}
Start-KeepAwake
Start-RunTranscript

try {
    if ($Run.Only.Count) { Write-Host "Only running steps matching: $($Run.Only -join ', ')" }
    if ($Run.Skip.Count) { Write-Host "Skipping steps matching: $($Run.Skip -join ', ')" }

    Remove-OldLogs $Settings.LogRetentionMonths

    $preflight = Test-Preflight $Settings
    if ($preflight.Problems.Count) {
        Write-CancelledRun $preflight.Problems $Settings.Notifications
        Wait-ForUser 'Nothing was updated. Press Enter to close'
        exit 1
    }
    foreach ($w in $preflight.Warnings) { Write-Host $w -ForegroundColor Yellow }

    foreach ($step in $steps) {
        if (-not (Get-StepSkipReason $step)) { Invoke-Step $step }
    }

    # Look for newly installed things that could get a step of their own.
    $suggestions = @(); $newSuggestions = @()
    if ($Settings.SuggestNewSteps) {
        try {
            $suggestions = @(Find-StepSuggestions $steps)
            $newSuggestions = @(Update-StepSuggestions (Join-Path $PSScriptRoot 'suggested-steps') $steps $suggestions)
        } catch {
            Write-Host "Couldn't check for new things to update: $_" -ForegroundColor Yellow
        }
    }

    $info = @{
        Warnings       = $preflight.Warnings
        Suggestions    = $suggestions
        NewSuggestions = $newSuggestions
        Restart        = Test-RestartPending
        Slow           = @()
        Usual          = @{}
        ReportPath     = $null
    }
    # The report is a bonus: a problem writing it mustn't hide the summary.
    try {
        Add-RunHistory
        $info.Usual = Get-UsualMinutes (Get-RunHistory)
        $info.Slow = @(Get-SlowSteps $info.Usual)
        $info.ReportPath = Write-RunReport $info
        [void](Write-HistoryPage)
    } catch {
        Write-Host "Couldn't write the HTML report: $_" -ForegroundColor Yellow
    }

    Write-RunSummary $Settings.Notifications $info
    Write-Host ""
    Write-Host "Reports saved in $($Run.LogRoot)"
    if ($info.ReportPath) { Write-Host "This run's report: $($info.ReportPath)" }
} finally {
    Stop-RunTranscript
    Stop-KeepAwake
    Exit-SingleRun
}
Wait-ForUser 'Done. Press Enter to close'
