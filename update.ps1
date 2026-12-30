# Keeps this PC up to date. Run via update.cmd (double-click).
#
# Options (pass them to update.cmd or update.ps1):
#   -Only winget,pip      run only the steps whose names contain one of these words
#   -Skip "Disk cleanup"  skip the steps whose names contain one of these words
#   -List                 show the steps and whether each would run, without running anything
#   -Check                show what would be updated, without installing anything
#   -History              open the page with every past run (update-logs\History.html)
#   -Menu                 a menu of everything below (menu.cmd)
#   -Settings             a window to change the settings (settings.cmd)
#   -Window Biggest       one of the menu's windows by itself (the tray icon's Tools)
#   -Window Run           a run in a window instead of the terminal; also with -Only, -Skip or -Check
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
    [switch]$Tray,            # the status icon by the clock (tray.cmd)
    [switch]$Doctor,          # quick checks of what runs depend on (winget, internet, schedule, ...)
    [string]$Link,            # an update-windows: link (the report's Go back links)
    [switch]$Quiet,           # with -Uninstall: don't ask, and leave the logs (the installer's uninstaller)
    [string]$Window,          # one of the menu's windows by itself: Biggest, Duplicates, Logs, Run, ...
    [switch]$Windowed,        # a window shows this run (lib\RunWindow.ps1): ask nothing in the terminal
    [switch]$AfterInstall,    # from the installer: Update-OwnSetup
    [string]$Splash           # from Update Windows.exe: what tells it a window is on the screen
)

# PowerShell looks for modules in your Documents first, where any program of yours can put one: those of Windows and
# Program Files first instead, as runs are administrator. (Not left out: PowerShell would put them back in front.)
$folders, $own = @($env:PSModulePath -split ';' | Where-Object { $_ }).Where({ $p = $_; @($env:ProgramFiles, $env:SystemRoot | Where-Object { $p.StartsWith("$_\", [StringComparison]::OrdinalIgnoreCase) }).Count }, 'Split')
$env:PSModulePath = (@($folders) + @($own)) -join ';'
# Thailand, Saudi Arabia and Iran count years differently: files, logs and the history all use this one.
$culture = [Globalization.CultureInfo]::CurrentCulture
if ($culture.DateTimeFormat.Calendar -isnot [Globalization.GregorianCalendar]) {
    try {
        $culture = $culture.Clone()
        $culture.DateTimeFormat.Calendar = New-Object Globalization.GregorianCalendar
        [Threading.Thread]::CurrentThread.CurrentCulture = $culture
        [Globalization.CultureInfo]::DefaultThreadCurrentCulture = $culture
    } catch { }
}
. (Join-Path $PSScriptRoot 'lib\StepHelpers.ps1')
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Session.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Theme.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Ui.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Settings.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\SettingsWindow.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Menu.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\MenuWindows.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\RunWindow.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Logging.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Runner.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Discovery.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Report.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Alerts.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Trends.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Presence.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\Tray.ps1'))
. (Get-ScriptFile (Join-Path $PSScriptRoot 'lib\FirstStart.ps1'))

$SplashName = $Splash
$DataFolder = Get-DataFolder $PSScriptRoot   # settings.local.psd1 and update-logs

if ($History) {
    $page = Join-Path $DataFolder 'update-logs\History.html'
    if (Test-Path -LiteralPath $page) { Start-Process $page } else { Write-Host 'No runs recorded yet.' }
    exit
}

# Relaunch as administrator once, so installers don't each ask for admin rights. Listing the steps
# showing a run going on, and changing settings don't need it (the settings window asks only to apply a new schedule).
if (-not $List -and -not $EditSettings -and -not $MorningSummary -and -not $Tray -and -not $Doctor -and $Window -ne 'Progress' -and -not (Test-IsAdmin)) {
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
    Only       = Split-StepPatterns $Only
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
}
$Settings = $Run.Settings   # for the steps' When conditions
$LogRoot  = $Run.LogRoot

if ($MorningSummary) {
    Show-MorningSummaryWhenBack
    exit
}
if ($Tray) {
    Show-TrayIcon $PSScriptRoot
    exit
}

if ($AfterInstall) {
    Update-OwnSetup $PSScriptRoot
    exit
}

if ($EditSettings) {
    Show-SettingsWindow $PSScriptRoot
    exit
}
if ($Link) {
    # Only the dashboard, or the undo window with a run and an app picked (ConvertFrom-UpdateLink checks the link).
    $what = ConvertFrom-UpdateLink $Link
    if ($what -and $what.Action -eq 'dashboard') { Show-MenuWindow $PSScriptRoot 'Dashboard' }
    elseif ($what) {
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.Application]::EnableVisualStyles()
        $msg = Show-UndoWindow $PSScriptRoot $what.Run $what.Name
        if ($msg) { [void](Show-Message @("$msg", 'Update Windows')) }
    }
    exit
}
if ($Doctor) {
    Show-DoctorReport @(Get-DoctorChecks $Settings $Run.LogRoot @($SettingProblems))
    exit
}
# Problems in the settings files (a typo, a value that doesn't fit); the report lists them too.
foreach ($p in $SettingProblems) { Write-Host $p -ForegroundColor Yellow }

# The first time: what it does, and a few choices. The menu comes after.
if (($Menu -or $Window -eq 'Dashboard') -and (Test-FirstStart $PSScriptRoot) -and -not (Show-FirstStart $PSScriptRoot)) { exit }

if ($Menu) {
    Show-Menu $PSScriptRoot
    exit
}
if ($Window -in 'Run', 'Progress') {
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Application]::EnableVisualStyles()
    $options = @($(if ($Check) { '-Check' }), $(if ($Run.Only.Count) { '-Only', ($Run.Only -join ',') }), $(if ($Run.Skip.Count) { '-Skip', ($Run.Skip -join ',') })) | ForEach-Object { $_ }
    if ($Window -eq 'Run') { Show-RunWindow $PSScriptRoot @($options | Where-Object { $_ }) } else { Show-RunWindow $PSScriptRoot $null }
    exit
}
if ($Window) {
    Show-MenuWindow $PSScriptRoot $Window
    exit
}

if ($Schedule) {
    if (Test-OtherAccount) {
        if ($Windowed) { [void](Show-Message @((Get-OtherAccountText), 'Update Windows', 'OK', 'Warning')) } else { Write-Host (Get-OtherAccountText) -ForegroundColor Yellow; Wait-ForUser 'Press Enter to close' }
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

$info = $null; $checked = $false
try {
    if ($Run.Only.Count) { Write-Host "Only running steps matching: $($Run.Only -join ', ')" }
    if ($Run.Skip.Count) { Write-Host "Skipping steps matching: $($Run.Skip -join ', ')" }
    # Progress left from before means that run was cut off (power cut, killed): say so in this run's
    # report. (A check run doesn't touch it, so the next real run still can.) A request to stop left
    # from before doesn't count.
    $interrupted = $null
    if (-not $Check) {
        $left = Get-RunProgress $Run.LogRoot
        if ($left) {
            try { $interrupted = Get-InterruptedRunWarning $left; Write-Host $interrupted -ForegroundColor Yellow } catch { }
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

    # Lists of what's installed, before and after, to show what the run changed.
    $appDir = $null
    if ($Settings.SaveAppLists) {
        $appDir = Join-Path $Run.LogRoot "App lists\$($Run.Month)\$($Run.Started.ToString('yyyy-MM-dd_HHmmss'))"
        Write-Host 'Saving lists of installed apps...'
        Set-RunView @{ Phase = 'Listing the installed apps, to see later what changed...' }
        try { [void](Save-AppLists (Join-Path $appDir 'before')) }
        catch { Write-Host "Couldn't save the app lists: $_" -ForegroundColor Yellow; $appDir = $null }
    }

    # Each step that should run, with its progress for the menu and the tray (step 5 of 26). The
    # count is a first guess: whether a step runs is decided just before it (an earlier step may
    # install the tool it needs). After "Stop the run", the rest don't run.
    try { $Run.Repeated = Get-RepeatedFailures (Get-RunHistory) } catch { $Run.Repeated = @{} }
    $total = @($steps | Where-Object { -not (Get-StepSkipReason $_) }).Count
    # Checks marked Parallel that come one after another run side by side, ParallelChecks at a time.
    $number = 0
    $group = New-Object 'System.Collections.Generic.List[hashtable]'
    $progress = { param($s) $script:number++; Set-RunProgress $s.Name $script:number ([math]::Max($script:number, $total)); Set-RunViewStep $s.Name 'running' }
    $runGroup = {
        if ($group.Count -eq 1) { & $progress $group[0]; Invoke-Step $group[0] }
        elseif ($group.Count) { Invoke-StepGroup $group.ToArray() ([int]$Settings.ParallelChecks) $progress }
        $group.Clear()
    }
    $order = if ([int]$Settings.ParallelChecks -gt 1) { Get-RunOrder $steps } else { $steps }
    Set-RunViewSteps @($order | Where-Object { -not (Get-StepSkipReason $_) } | ForEach-Object { $_.Name })
    foreach ($step in $order) {
        $why = Get-StepSkipReason $step
        if (-not $why -and (Test-StopRequested)) { $why = 'stopped by you' }
        if ($why) { $Run.Skipped[$step.Name] = $why; Set-RunViewStep $step.Name 'skipped' $why; continue }
        if ($step.Parallel -and [int]$Settings.ParallelChecks -gt 1) { $group.Add($step); continue }
        . $runGroup
        & $progress $step
        Invoke-Step $step
    }
    . $runGroup
    try { Save-WarningMemory } catch { Write-Host "Couldn't remember this run's warnings: $_" -ForegroundColor Yellow }
    if (Test-StopRequested) { $Run.Stopped = $true; Write-Host ''; Write-Host 'Stopped by you: the steps after that were not run.' -ForegroundColor Yellow; Set-RunView @{ Outcome = 'stopped' } }
    Set-RunView @{ Phase = 'Almost done: seeing what changed, and writing the report...' }
    Clear-RunProgress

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
    # What the cleanup could free, measured meanwhile: it takes about as long as the lists below.
    $measuring = Start-CleanupSizes $Settings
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
        Write-Host ""
        Write-Host 'Saving lists of installed apps again, to see what changed...'
        try {
            [void](Save-AppLists (Join-Path $appDir 'after'))
            $info.Changes = @(Compare-AppLists (Join-Path $appDir 'before') (Join-Path $appDir 'after'))
            # Links to what's new in each update, for the report.
            if ($info.Changes.Count) {
                try { $info.Changes = @(Add-ReleaseNotesLinks $info.Changes) } catch { Write-Host "Couldn't look up the release notes: $_" -ForegroundColor Yellow }
            }
        } catch { Write-Host "Couldn't compare the app lists: $_" -ForegroundColor Yellow }
    }
    if ($measuring.Handle.AsyncWaitHandle.WaitOne(120000)) { $info.CleanupSizes = @(Receive-CleanupSizes $measuring) } else { $Run.LeftBehind = $true }
    # Measurements for History.html's charts (trends.csv): what the steps recorded, and how many
    # apps this run updated.
    try {
        if ($null -ne $info.Changes) { $Run.Trends.Add([pscustomobject]@{ Measure = 'Apps updated'; Item = ''; Value = @($info.Changes).Count }) }
        # The health score (0-100), from the checks' last results and the free space.
        $info.Health = Get-HealthScore (Get-LatestStatuses (Get-RunHistory) $Run.Results) $info.Drives $Settings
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
        try { Add-RunHistory } catch { $info.Warnings += "This run couldn't be added to history.csv: is it open in another program? ($($_.Exception.Message))" }
        $info.Usual = Get-UsualMinutes (Get-RunHistory)
        $info.Slow = @(Get-SlowSteps $info.Usual)
        # The report's Go back links open the undo window (update-windows: links, this user only).
        try { Register-LinkHandler $PSCommandPath } catch { Write-Host "Couldn't set up the report's Go back links: $_" }
        $info.ReportPath = Write-RunReport $info
        [void](Write-MonthPage)
        [void](Write-HistoryPage)
    } catch {
        Write-Host "Couldn't write the HTML report: $_" -ForegroundColor Yellow
    }

    Write-RunSummary $Settings.Notifications $info
    Send-RunAlerts $info
    $summary = New-MorningSummary $info
    try {
        $held = Send-WeeklyDigest
        if ($held) { $summary.Lines = @($summary.Lines) + '' + $held.Title + @($held.Lines); $summary.News = $true }
    } catch { Write-Host "Couldn't send the weekly digest: $_" -ForegroundColor Yellow }
    Request-MorningSummary $summary $info.ReportPath $PSCommandPath
    Write-Host ""
    Write-Host "Reports saved in $($Run.LogRoot)"
    if ($info.ReportPath) { Write-Host "This run's report: $($info.ReportPath)" }
    Set-RunView @{
        Report = "$($info.ReportPath)"; Restart = [bool]$info.Restart; Health = $(if ($info.Health) { $info.Health.Score })
        Messages = @($(if ($Settings.SelfUpdate -eq 'pull' -and (Get-WaitingUpdate $PSScriptRoot)) { 'A new version of Update Windows is being installed.' })
                     $(if ($info.Restart -and $Settings.RestartWhenNeeded -eq 'auto' -and -not $Run.Stopped) { "Windows restarts by itself in $($Settings.RestartDelayMinutes) minutes." }) | Where-Object { $_ })
        Done = $true
    }
} finally {
    if (-not $Check) { Clear-RunProgress } else { Clear-StopRequest }
    Stop-RunTranscript
    Stop-KeepAwake
    Restore-ConsoleInput
    # Not done by now: cancelled, a check, or an error ended it.
    if ($Run.View -and -not $Run.View.Done) { Set-RunView @{ Done = $true; Outcome = $(if ($Run.View.Outcome) { $Run.View.Outcome } elseif ($Check -and $checked) { '' } else { 'broken' }) } }
    Exit-SingleRun
}
try { if ($Settings.SelfUpdate -eq 'pull') { Install-WaitingUpdate $PSScriptRoot } } catch { Write-Host "Couldn't install the new version of Update Windows: $_" -ForegroundColor Yellow }
if ($info -and $info.Restart -and $Run.Stopped) { Write-Host 'Restart when convenient to finish installing updates.' -ForegroundColor Yellow }
elseif ($info) { Invoke-RestartIfNeeded $info.Restart $Settings $Run.Unattended }
Wait-ForUser 'Done. Press Enter to close'
if ($Run.LeftBehind) { [Environment]::Exit(0) }   # a step stuck inside Windows would keep this process for ever
