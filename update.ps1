# Keeps this PC up to date. Run via update.cmd (double-click).
#
# Options (pass them to update.cmd or update.ps1):
#   -Only winget,pip      run only the steps whose names contain one of these words
#   -Skip "Disk cleanup"  skip the steps whose names contain one of these words
#   -List                 show the steps and whether each would run, without running anything
#
# The steps themselves live in steps\ (one file each, run in file-name order); see README.md.
# Settings are in settings.psd1.

param(
    [string[]]$Only,
    [string[]]$Skip,
    [switch]$List
)

. (Join-Path $PSScriptRoot 'lib\StepHelpers.ps1')
. (Join-Path $PSScriptRoot 'lib\Session.ps1')
. (Join-Path $PSScriptRoot 'lib\Logging.ps1')
. (Join-Path $PSScriptRoot 'lib\Runner.ps1')
. (Join-Path $PSScriptRoot 'lib\Discovery.ps1')

# Relaunch as administrator once, so installers don't each ask for admin rights.
if (-not $List -and -not (Test-IsAdmin)) {
    Restart-Elevated $PSCommandPath $Only $Skip
    exit
}

# Shared state for this run; the lib\ functions read and update it.
$Run = @{
    LogRoot  = Join-Path $PSScriptRoot 'update-logs'
    Today    = Get-Date -Format 'yyyy-MM-dd'
    Month    = Get-Date -Format 'yyyy-MM'
    Settings = Read-Settings (Join-Path $PSScriptRoot 'settings.psd1')
    Only     = Split-StepPatterns $Only
    Skip     = Split-StepPatterns $Skip
    Results  = [ordered]@{}   # step name -> 'OK', 'OK (warnings)' or 'FAILED (...)'
    Notes    = @{}            # step name -> short note on what changed
}
$Settings = $Run.Settings   # for the steps' When conditions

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
    Read-Host 'Press Enter to close'
    exit 1
}
Start-KeepAwake
Start-RunTranscript

try {
    if ($Run.Only.Count) { Write-Host "Only running steps matching: $($Run.Only -join ', ')" }
    if ($Run.Skip.Count) { Write-Host "Skipping steps matching: $($Run.Skip -join ', ')" }

    Remove-OldLogs $Settings.LogRetentionMonths

    $problems = @(Test-Preflight $Settings)
    if ($problems.Count) {
        Write-CancelledRun $problems $Settings.Notifications
        Read-Host 'Nothing was updated. Press Enter to close'
        exit 1
    }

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

    Write-RunSummary $Settings.Notifications $suggestions $newSuggestions
    Write-Host ""
    Write-Host "Reports saved in $($Run.LogRoot)"
} finally {
    Stop-RunTranscript
    Stop-KeepAwake
    Exit-SingleRun
}
Read-Host "Done. Press Enter to close"
