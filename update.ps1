# Keeps this PC up to date. Run via update.cmd (double-click).
#
# Options (pass them to update.cmd or update.ps1):
#   -Only winget,pip      run only the steps whose names contain one of these words
#   -Skip "Disk cleanup"  skip the steps whose names contain one of these words
#   -Apps Mozilla.Firefox update only these apps (winget's ids, with commas between them) and run no other step
#   -List                 show the steps and whether each would run, without running anything
#   -Check                show what would be updated, without installing anything
#   -History              open the page with every past run (update-logs\History.html)
#   -Menu                 a menu of everything below (menu.cmd)
#   -Settings             a window to change the settings (settings.cmd)
#   -Window Biggest       the main window (the menu) with one of its tools open (the tray icon's Tools)
#   -Window Run           a run in a window instead of the terminal; also with -Only, -Skip, -Apps or -Check
#   -Window Progress      the window of the run going on
#   -Schedule             run by itself on ScheduleDays at ScheduleTime (enable-schedule.cmd)
#   -Unschedule           stop the scheduled runs (disable-schedule.cmd)
#   -Uninstall            remove what the script set up on this PC (uninstall.cmd)
#   -Unattended           never wait for Enter (used by the scheduled runs)
#
# The steps themselves live in steps\ (one file each, run in file-name order); see README.md.
# Settings are in settings.psd1 (and settings.local.psd1, if you create one).

param(
    [string[]]$Only,
    [string[]]$Skip,
    [string[]]$Apps,
    [switch]$List,
    [switch]$Check,
    [switch]$History,
    [switch]$Menu,
    [Alias('Settings')][switch]$EditSettings,   # $Settings is the settings themselves
    [switch]$Schedule,
    [switch]$Unschedule,
    [switch]$Uninstall,
    [switch]$Unattended,
    [switch]$MorningSummary,  # used by scheduled runs: show the last run's results once someone is back
    [switch]$Tray,            # the status icon by the clock (tray.cmd): "Update Windows.exe" is it, built first if need be
    [switch]$Doctor,          # quick checks of what runs depend on (winget, internet, schedule, ...)
    [string]$Link,            # an update-windows: link (the report's Go back links)
    [switch]$Quiet,           # with -Uninstall: don't ask, and leave the logs (the installer's uninstaller)
    [string]$Window,          # the main window at one of its tools (Biggest, Duplicates, Logs, ...), or Run or Progress
    [switch]$Windowed,        # a window shows this run (launcher\RunWindow.cs): ask nothing in the terminal
    [switch]$AfterInstall,    # from the installer: Update-OwnSetup
    [string]$Splash           # not used any more: programs before 1.9.0 give it
)

. "$PSScriptRoot\lib\Paths.ps1"
# The windows are "Update Windows.exe" itself.
if ($Window -or $Menu -or $EditSettings -or $Link -or $MorningSummary) {
    . "$PSScriptRoot\lib\StepHelpers.ps1"
    foreach ($lib in 'Session', 'Tray', 'WindowData') { . (Get-ScriptFile "$PSScriptRoot\lib\$lib.ps1") }
    Start-AppWindow $PSScriptRoot $PSBoundParameters
    exit
}
. "$PSScriptRoot\lib\StepHelpers.ps1"
foreach ($lib in 'Session', 'Settings', 'WindowData', 'Logging', 'Runner', 'Plan', 'Discovery', 'Report', 'Alerts', 'Trends', 'Presence', 'Tray') { . (Get-ScriptFile "$PSScriptRoot\lib\$lib.ps1") }

$DataFolder = Get-DataFolder $PSScriptRoot   # settings.local.psd1 and update-logs

if ($History) {
    $page = Join-Path $DataFolder 'update-logs\History.html'
    if (Test-Path -LiteralPath $page) { Start-Process $page } else { Write-Host 'No runs recorded yet.' }
    exit
}

# Only these apps. (Without one that can be, nothing runs, instead of everything.)
$picked = $null
if ($PSBoundParameters.ContainsKey('Apps')) {
    $picked = @(Split-StepPatterns $Apps | Where-Object { Test-AppId $_ })
    if (-not $picked.Count) { Write-Host 'None of these can be the id of an app, so nothing was updated.' -ForegroundColor Yellow; exit 1 }
}

# Relaunch as administrator once, so installers don't each ask for admin rights. Listing the steps doesn't need it.
if (-not $List -and -not $Tray -and -not $Doctor -and -not (Test-IsAdmin)) {
    Restart-Elevated $PSCommandPath $PSBoundParameters
    exit
}

# Shared state for this run; the lib\ functions read and update it.
$Run = @{
    LogRoot    = Join-Path $DataFolder 'update-logs'
    Started    = Get-Date
    Today      = Get-Date -Format 'yyyy-MM-dd'
    Month      = Get-Date -Format 'yyyy-MM'
    Settings   = Read-Settings (Join-Path $PSScriptRoot 'settings.psd1') (Get-LocalSettingsPath $PSScriptRoot)
    Only       = $(if ($picked) { @('winget apps') } else { Split-StepPatterns $Only })
    Skip       = Split-StepPatterns $Skip
    Unattended = [bool]$Unattended
    Windowed   = [bool]$Windowed
    View       = $null          # what the run's window shows (Start-RunView)
    Transcript = $null
    Results    = [ordered]@{}   # step name -> 'OK', 'OK (warnings)' or 'FAILED (...)'
    Notes      = @{}            # step name -> short note on what changed
    Minutes    = @{}            # step name -> how long it took
    Trends     = New-Object 'System.Collections.Generic.List[object]'   # measurements from Set-StepTrend
    Output     = @{}            # step name -> its last output lines, for the report
    Skipped    = [ordered]@{}   # step name -> why it didn't run
    Repeated   = @{}            # step name -> how it failed in each of its last runs (Get-RepeatedFailures)
    Stopped    = $false         # "Stop the run" ended it
    LeftBehind = $false         # a step that wouldn't stop is still there
    Stuck      = [ordered]@{}   # step name -> @{ Status; Count; Cause }: failed that same way again
    Began      = [ordered]@{}   # step name -> when it started (Start-PlanStep)
    Gentle     = $false         # takes it easy: fewer steps at a time, and those give way to other programs
}
# Picked by hand: also when the settings leave that step out.
if ($picked) { $Run.Settings.DisabledSteps = @($Run.Settings.DisabledSteps | Where-Object { $_ -and 'winget apps' -notlike "*$_*" }) }
$Settings = $Run.Settings   # for the steps' When conditions
$LogRoot  = $Run.LogRoot

if ($Tray) {
    Start-TrayIcon $PSScriptRoot
    exit
}

if ($AfterInstall) {
    Update-OwnSetup $PSScriptRoot
    exit
}

if ($Doctor) {
    Show-DoctorReport @(Get-DoctorChecks $Settings $Run.LogRoot @($SettingProblems))
    exit
}
# Problems in the settings files (a typo, a value that doesn't fit); the report lists them too.
foreach ($p in $SettingProblems) { Write-Host $p -ForegroundColor Yellow }

if ($Schedule) {
    if (Test-OtherAccount) {
        if ($Windowed) { Show-Message (Get-OtherAccountText) } else { Write-Host (Get-OtherAccountText) -ForegroundColor Yellow; Wait-ForUser 'Press Enter to close' }
        exit 1
    }
    Register-UpdateTask $PSCommandPath $Settings
    $days = if (@($Settings.ScheduleDays | Select-Object -Unique).Count -ge 7) { 'day' } else { $Settings.ScheduleDays -join ', ' }
    Write-Host "Updates will run every $days at $($Settings.ScheduleTime) (while you're signed in)." -ForegroundColor Green
    Write-Host (Get-UpdateTaskStatus)
    Write-Host 'To change it: settings.cmd (Schedule), or edit ScheduleDays / ScheduleTime and run enable-schedule.cmd again.'
    Write-Host 'To stop it: disable-schedule.cmd'
    Wait-ForUser 'Press Enter to close'
    exit
}
if ($Unschedule) {
    if (Unregister-UpdateTask) { Write-Host 'The scheduled runs are switched off.' -ForegroundColor Green } else { Write-Host 'There were no scheduled runs.' }
    Wait-ForUser 'Press Enter to close'
    exit
}

if ($Uninstall) {
    Invoke-Uninstall $PSScriptRoot $Run.LogRoot -Quiet:$Quiet
    if ($Quiet) { exit }
    Read-Host 'Press Enter to close' | Out-Null
    exit
}

$steps = @(Get-AllSteps $PSScriptRoot)
if ($picked) { foreach ($s in $steps) { if ($s.Name -eq 'winget apps') { $s.Variables = @{ OnlyApps = [string[]]$picked } } } }

if ($List) {
    Show-StepList $steps
    Write-Host ""
    Write-Host (Get-UpdateTaskStatus)
    $suggestions = @(Find-StepSuggestions $steps)
    if ($suggestions.Count) {
        Write-Host ""
        Write-Host "Found on this PC but not updated yet (switch them on in the menu: Update > Extra steps):"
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
Disable-QuickEdit   # a click in the window would otherwise pause the run
Start-RunTranscript
if ($Run.Windowed -or $Run.Unattended) { Disable-ConsoleInput }
Start-RunView $(if ($Check) { 'check' } else { 'run' }) 'Getting ready...'

$info = $null; $checked = $false; $broken = $null
try {
    if ($picked) { Write-Host "Only updating these apps: $($picked -join ', ')" }
    elseif ($Run.Only.Count) { Write-Host "Only running steps matching: $($Run.Only -join ', ')" }
    if ($Run.Skip.Count) { Write-Host "Skipping steps matching: $($Run.Skip -join ', ')" }
    # Progress left from before means that run was cut off (power cut, killed): say so in this run's
    # report. (A check run doesn't touch it, so the next real run still can.) A request to stop left
    # from before doesn't count.
    $interrupted = $null
    if (-not $Check) {
        $left = Get-RunProgress $Run.LogRoot
        if ($left) {
            try { $interrupted = "$(Get-InterruptedRunWarning $left)$(if ($left.Also) { " Going on at the same time: $($left.Also)." })"; Write-Host $interrupted -ForegroundColor Yellow } catch { }
        }
        Clear-RunProgress
        Import-WarningMemory   # so a warning that comes back run after run says so
    } else { Clear-StopRequest }

    $zipped = @()
    try {
        Remove-OldLogs $Settings.LogRetentionMonths
        $zipped = @(Compress-OldLogs $Run.LogRoot $Settings.CompressLogsAfterMonths)
    } catch { Write-Host "Couldn't tidy up the old logs: $_" -ForegroundColor Yellow }
    if ($zipped.Count) { Write-Host "Zipped $($zipped.Count) month(s) of logs (e.g. $($zipped[0]).zip)." }
    Remove-RetiredPage
    foreach ($gone in @(Remove-RetiredLogs)) { Write-Host "Removed the logs of the old '$gone' step (it's one step per Python now)." }

    # Scheduled runs don't start while someone is using the PC (up to WaitWhileInUseMinutes).
    if ($Run.Unattended -and $Settings.WaitWhileInUse -and -not $Check) { Set-RunView @{ Phase = "Waiting until you're not using the PC..." }; [void](Wait-WhilePCInUse $Settings) }
    if (-not $Check -and (Test-StopRequested)) {
        Write-Host 'Stopped by you before it started: nothing was updated.' -ForegroundColor Yellow
        Set-RunView @{ Outcome = 'stopped'; Done = $true }
        exit
    }

    Set-RunView @{ Phase = 'Looking at the internet connection, power and free space...' }
    $cleanupOnly = -not $Check -and "$(@($steps | Where-Object { -not (Get-StepSkipReason $_) } | ForEach-Object { $_.Name }) -join '|')" -eq 'Disk cleanup'
    $preflight = Test-Preflight $Settings (Get-PreflightState $(if ($Run.Unattended) { 5 } else { 1 })) -CheckOnly:$Check -CleanupOnly:$cleanupOnly
    # Without your settings a run would do what you switched off.
    if ($SettingsUnreadable -and -not $Check) { $preflight.Problems = @($preflight.Problems) + "$SettingsUnreadable Nothing was updated: correct the file, or open the settings and save them again." }
    if ($preflight.Problems.Count) {
        Set-RunView @{ Outcome = 'cancelled'; Messages = @($preflight.Problems) }
        Write-CancelledRun $preflight.Problems $Settings.Notifications
        if (-not $Check) {
            Send-CancelAlerts $preflight.Problems
            Request-MorningSummary (New-MorningSummary @{} $preflight.Problems) $null $PSCommandPath
        }
        if ($preflight.LowSpace) { Write-Host ""; [void](Show-BiggestFolders "$env:SystemDrive\") }
        Wait-ForUser 'Nothing was updated. Press Enter to close'
        exit 1
    }
    foreach ($w in $preflight.Warnings) { Write-Host $w -ForegroundColor Yellow }
    $Run.OnBattery = $preflight.OnBattery   # steps marked Heavy wait (LightRunOnBattery)

    if ($Check) {
        Write-Host 'Checking for updates - nothing will be installed.' -ForegroundColor Cyan
        $toCheck = @(foreach ($step in $steps) { if (-not (Get-StepSkipReason $step)) { ConvertTo-CheckStep $step } }) | Where-Object { $_ }
        Set-RunViewSteps @($toCheck | ForEach-Object { $_.Name })
        foreach ($checkStep in $toCheck) {
            if (Test-StopRequested) { Set-RunViewStep $checkStep.Name 'skipped' 'stopped by you'; continue }
            Set-RunViewStep $checkStep.Name 'running'
            Invoke-Step $checkStep
        }
        if (Test-StopRequested) { Set-RunView @{ Outcome = 'stopped' } }
        $checked = $true
        Write-CheckSummary $Settings.Notifications @($steps | Where-Object { -not $_.Check -and -not (Get-StepSkipReason $_) })
        Wait-ForUser 'Nothing was installed. Press Enter to close'
        return
    }

    # The usual times, for the order of the steps and the time left.
    $pastRuns = @(); $usual = @{}
    try { $pastRuns = @(Get-RunHistory); $Run.Repeated = Get-RepeatedFailures $pastRuns } catch { $Run.Repeated = @{} }
    try { $usual = Get-UsualMinutes $pastRuns } catch { Write-Verbose "No times: $_" }

    # Lists of what's installed, before and after, to show what the run changed: two steps more, so that others run beside them.
    $appDir = $null; $work = $steps
    if ($Settings.SaveAppLists) {
        $appDir = Join-Path $Run.LogRoot "App lists\$($Run.Month)\$($Run.Started.ToString('yyyy-MM-dd_HHmmss'))"
        $work = @(Add-AppListSteps $steps $appDir)
        # Left out by -Only or -Skip: made here then.
        if (@($work | Where-Object { $_.Internal -and (Get-StepSkipReason $_) }).Count) {
            $work = $steps
            Write-Host 'Saving lists of installed apps...'
            Set-RunView @{ Phase = 'Listing the installed apps, to see later what changed...' }
            try { [void](Save-AppLists (Join-Path $appDir 'before')) } catch { Write-Host "Couldn't save the app lists: $_" -ForegroundColor Yellow }
        }
    }

    # Which steps wait for which (lib\Plan.ps1), and how many run at a time. Which ones will run is a first guess: it's decided
    # just before each one (an earlier step may install the tool it needs). After "Stop the run", the rest don't run.
    $today = @{}
    try { $today = Get-MinutesToday $usual $Settings } catch { Write-Verbose "No times: $_" }
    $begun = Get-Date
    $plan = @(Get-RunPlan $work $today)
    $gentle = Get-GentleReason
    $Run.Gentle = [bool]$gentle
    $slots = Get-RunSlots $Settings $Run.Gentle
    if ($gentle -and $slots -gt 1) { Write-Host "Taking it easy, as ${gentle}: at most $slots steps at a time." }
    $runs = [string[]]@($work | Where-Object { -not (Get-StepSkipReason $_) } | ForEach-Object { $_.Name })
    try { Set-RunView @{ Steps = @(Get-PlanView $plan $slots $runs $today) } } catch { Write-Verbose "No times: $_"; Set-RunViewSteps $runs }
    $total = $runs.Count
    # (Also when an error ends the run: they aren't for the history.)
    try { Invoke-RunPlan -Plan $plan -Slots $slots -OnStart { param($step) Start-PlanStep $step $total } }
    finally { Remove-InternalResults $work }
    try { Save-WarningMemory } catch { Write-Host "Couldn't remember this run's warnings: $_" -ForegroundColor Yellow }
    if (Test-StopRequested) { $Run.Stopped = $true; Write-Host ''; Write-Host 'Stopped by you: the steps after that were not run.' -ForegroundColor Yellow; Set-RunView @{ Outcome = 'stopped' } }
    Set-RunView @{ Phase = 'Almost done: seeing what changed, and writing the report...' }
    Clear-RunProgress
    # What the cleanup could free, measured beside all that follows.
    $measuring = Start-CleanupSizes $Settings

    # Look for newly installed things that an extra step could update.
    $suggestions = @(); $newSuggestions = @()
    if ($Settings.SuggestNewSteps) {
        try {
            $suggestions = @(Find-StepSuggestions $steps)
            $newSuggestions = @(Select-NewSuggestions $suggestions)
        } catch {
            Write-Host "Couldn't check for new things to update: $_" -ForegroundColor Yellow
        }
    }

    $info = @{
        Warnings       = @($interrupted | Where-Object { $_ }) + @($SettingProblems) + @($Run.StepProblems | Where-Object { $_ }) + @($preflight.Warnings) + @(Get-StuckWarnings $Run.Stuck)
        Suggestions    = $suggestions
        NewSuggestions = $newSuggestions
        Restart        = Test-RestartPending
        RestartReasons = @(Get-RestartPendingReasons)
        Changes        = $null
        Slow           = @()
        Usual          = @{}
        ReportPath     = $null
        Drives         = @()   # free space now (Get-DiskSpace) and before (disk-space.csv), for the report
        DrivesBefore   = @()
        Grown          = @()   # folders that grew (the Disk space report step)
        Measured       = @()   # this run's measurements, and trends.csv before them
        TrendsBefore   = @()
        CleanupSizes   = @()   # what the Disk cleanup step cleans, and how much space it takes up now
        Health         = $null # Get-HealthScore
    }
    # Free space on each drive over time: warn about a sudden drop, or one heading for MinFreeSpaceGB.
    try {
        $drives = @(Get-DiskSpace)
        $before = @(Get-DiskSpaceRows)
        $grown = @(Get-FolderGrowth)
        foreach ($d in $drives) { $info.Warnings += @(Get-DiskTrendWarnings $before $d $Settings (Get-Date) $grown) }
        $info.Drives = $drives; $info.DrivesBefore = $before; $info.Grown = $grown
        Add-DiskSpaceRows $drives
    } catch { Write-Host "Couldn't record the free space: $_" -ForegroundColor Yellow }
    if ($appDir) {
        $before = Join-Path $appDir 'before'; $after = Join-Path $appDir 'after'
        try {
            if (-not (Test-AppLists $before)) { throw 'the list from before the run is not there' }
            # No step made it: the run was stopped, or -Only left it out.
            if (-not (Test-AppLists $after)) { Write-Host ''; Write-Host 'Saving lists of installed apps again, to see what changed...'; [void](Save-AppLists $after) }
            $info.Changes = @(Compare-AppLists $before $after)
            # Links to what's new in each update, for the report.
            if ($info.Changes.Count) {
                try { $info.Changes = @(Add-ReleaseNotesLinks $info.Changes) } catch { Write-Host "Couldn't look up the release notes: $_" -ForegroundColor Yellow }
            }
        } catch { Write-Host "Couldn't compare the app lists: $_" -ForegroundColor Yellow }
    }
    if ($measuring.Handle.AsyncWaitHandle.WaitOne(120000)) { $info.CleanupSizes = Receive-CleanupSizes $measuring } else { $Run.LeftBehind = $true }
    # Measurements for History.html's charts (trends.csv): what the steps recorded, how many
    # apps this run updated, and how long it took.
    try {
        $Run.Length = [math]::Round(((Get-Date) - $begun).TotalMinutes, 1)
        $Run.Trends.Add([pscustomobject]@{ Measure = 'Run minutes'; Item = ''; Value = $Run.Length })
        if ($null -ne $info.Changes) { $Run.Trends.Add([pscustomobject]@{ Measure = 'Apps updated'; Item = ''; Value = @($info.Changes).Count }) }
        # The health score (0-100), from the checks' last results and the free space.
        $info.Health = Get-HealthScore (Get-LatestStatuses $pastRuns $Run.Results) $info.Drives $Settings
        if ($info.Health) {
            $Run.Trends.Add([pscustomobject]@{ Measure = 'Health score'; Item = ''; Value = $info.Health.Score })
            # A big drop since the last run: a warning in the report, and a notification (HealthDropAlert).
            $drop = Get-HealthDrop (Get-SavedHealthScore) $info.Health $Settings.HealthDropAlert
            if ($drop) {
                $info.Warnings += $drop.Text
                try { Send-HealthDropAlert $drop } catch { Write-Host "Couldn't send the health alert: $_" -ForegroundColor Yellow }
            }
            Save-HealthScore $info.Health
        }
        $measured = $Run.Trends.ToArray()
        $info.Measured = $measured; $info.TrendsBefore = @(Get-TrendRows)
        $info.Warnings += @(Get-TrendWarnings $info.TrendsBefore $measured)
        Add-TrendRows $measured
    } catch { Write-Host "Couldn't record the trends: $_" -ForegroundColor Yellow }
    # The report is a bonus: a problem writing it mustn't hide the summary.
    try {
        try { Add-RunHistory; $Run.Recorded = $true } catch { $info.Warnings += "This run couldn't be added to history.csv: is it open in another program? ($($_.Exception.Message))" }
        $info.Usual = $usual
        $info.Slow = @(Get-SlowSteps $info.Usual)
        # The report's Go back links open the undo window (update-windows: links, this user only).
        try { Register-LinkHandler $PSCommandPath } catch { Write-Host "Couldn't set up the report's Go back links: $_" }
        $info.ReportPath = Write-RunReport $info
    } catch {
        Write-Host "Couldn't write the HTML report: $_" -ForegroundColor Yellow
    }

    Write-RunSummary $Settings.Notifications $info
    Write-Host ""
    Write-Host "Reports saved in $($Run.LogRoot)"
    if ($info.ReportPath) { Write-Host "This run's report: $($info.ReportPath)" }
    # Stopped while the report was written: at least no restart.
    if (Test-StopRequested) { $Run.Stopped = $true }
    # Its window says it's done now: what is left takes seconds, and changes nothing about the results.
    Set-RunView @{
        Report = "$($info.ReportPath)"; Restart = [bool]$info.Restart; Health = $(if ($info.Health) { $info.Health.Score })
        Messages = @((Get-RunResultText $info)
                     $(if ($Settings.SelfUpdate -eq 'pull' -and (Get-WaitingUpdate $PSScriptRoot)) { 'A new version of Update Windows is being installed.' })
                     $(if ($info.Restart -and $Settings.RestartWhenNeeded -eq 'auto' -and -not $Run.Stopped) { "Windows restarts by itself in $($Settings.RestartDelayMinutes) minutes." }) | Where-Object { $_ })
        Done = $true
    }
    try { Send-RunAlerts $info } catch { Write-Host "Couldn't send the alerts: $_" -ForegroundColor Yellow }
    $summary = New-MorningSummary $info
    try {
        $held = Send-WeeklyDigest
        if ($held) { $summary.Lines = @($summary.Lines) + '' + $held.Title + @($held.Lines); $summary.News = $true }
    } catch { Write-Host "Couldn't send the weekly digest: $_" -ForegroundColor Yellow }
    try { Request-MorningSummary $summary $info.ReportPath $PSCommandPath } catch { Write-Host "Couldn't keep the summary for later: $_" -ForegroundColor Yellow }
    # The pages about all runs. Each run writes them again from history.csv, so one that fails here only comes later.
    foreach ($page in 'Write-MonthPage', 'Write-HistoryPage') {
        try { [void](& $page) } catch { Write-Host "Couldn't write the page about all runs: $_" -ForegroundColor Yellow }
    }
    if (Test-StopRequested) { $Run.Stopped = $true }
} catch {
    # Never without a word: a scheduled run has nobody looking.
    $broken = "$($_.Exception.Message)"
    Write-Host "Something went wrong, and the run ended here: $broken" -ForegroundColor Red
    Write-Host "$($_.ScriptStackTrace)"
    Set-RunView @{ Outcome = 'broken'; Messages = @("Something went wrong: $broken") }
    if (-not $Check) { Save-BrokenRun $broken $PSCommandPath }
} finally {
    if (-not $Check) { Clear-RunProgress } else { Clear-StopRequest }
    Stop-RunTranscript
    Stop-KeepAwake
    Restore-ConsoleInput
    # Not done by now: cancelled, a check, or an error ended it.
    if ($Run.View -and -not $Run.View.Done) { Set-RunView @{ Done = $true; Outcome = $(if ($Run.View.Outcome) { $Run.View.Outcome } elseif ($Check -and $checked) { '' } else { 'broken' }) } }
    Exit-SingleRun
    # A check ends before the last line below.
    if ($Check -and $Run.LeftBehind) { [Environment]::Exit([int][bool]$broken) }
}
try { if ($Settings.SelfUpdate -eq 'pull') { Install-WaitingUpdate $PSScriptRoot } } catch { Write-Host "Couldn't install the new version of Update Windows: $_" -ForegroundColor Yellow }
if ($info -and $info.Restart -and $Run.Stopped) { Write-Host 'Restart when convenient to finish installing updates.' -ForegroundColor Yellow }
elseif ($info) { Invoke-RestartIfNeeded $info.Restart $Settings $Run.Unattended }
Wait-ForUser 'Done. Press Enter to close'
if ($Run.LeftBehind) { [Environment]::Exit([int][bool]$broken) }   # a step stuck inside Windows would keep this process for ever
if ($broken) { exit 1 }
