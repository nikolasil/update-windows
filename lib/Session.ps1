# Everything about the run as a whole: admin rights, settings, the single-run lock,
# keeping the PC awake, the checks before starting, and the end-of-run notification.

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

# The powershell.exe arguments that run update.ps1 with the same options ($PSBoundParameters).
function Get-RelaunchArguments([string]$ScriptPath, [hashtable]$Options) {
    $argList = "$(if (Test-HiddenStart $Options) { '-WindowStyle Hidden ' })-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`""
    foreach ($k in ($Options.Keys | Sort-Object)) {
        $v = $Options[$k]
        if ($v -is [switch] -or $v -is [bool]) { if ($v) { $argList += " -$k" } }
        elseif ($v) { $argList += " -$k `"$((@($v)) -join ',')`"" }
    }
    $argList
}

# Whether update.ps1 shows a window of its own with these options, so its terminal needn't be seen.
function Test-HiddenStart([hashtable]$Options) { [bool]($Options.Window -or $Options.Link -or $Options.Menu -or $Options.EditSettings -or $Options.Windowed) }

# Starts update.ps1 again as administrator with the same options.
function Restart-Elevated([string]$ScriptPath, [hashtable]$Options) {
    $style = if (Test-HiddenStart $Options) { 'Hidden' } else { 'Normal' }
    Start-Process powershell -Verb RunAs -WindowStyle $style -ArgumentList (Get-RelaunchArguments $ScriptPath $Options)
}

# ----- Starting the tool without a terminal -----

$LauncherName = 'Update Windows.exe'   # launcher\Launcher.cs; an installed copy has it, a git copy may not

# Options for update.ps1 as one text: '-Only', 'a,b' -> -Only "a,b".
function ConvertTo-OptionText([string[]]$Options) { @($Options | Where-Object { $_ } | ForEach-Object { if ($_ -match '^-\w+$') { $_ } else { "`"$($_ -replace '"', '')`"" } }) -join ' ' }

# The program and arguments that start this copy with $Options, for shortcuts, the schedule and links.
function Get-AppCommand([string]$Root, [string]$Options) {
    $exe = Join-Path $Root $LauncherName
    if (Test-Path -LiteralPath $exe) { return @{ File = $exe; Arguments = $Options } }
    @{ File = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
       Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" $Options".TrimEnd() }
}

# Whether a command line starts the copy in $Root, in either way.
function Test-AppCommand([string]$Command, [string]$Root) {
    foreach ($f in 'update.ps1', $LauncherName) { if ($Command.IndexOf((Join-Path $Root $f), [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true } }
    $false
}

# Whether a shortcut is there and opens the copy in $Root. One that can't be read: no.
function Test-OwnShortcut([string]$Path, [string]$Root) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
        (Test-AppCommand "$($lnk.TargetPath) $($lnk.Arguments)" $Root) -or $lnk.TargetPath -eq (Join-Path $Root 'menu.cmd')
    } catch { $false }
}

# Starts it now: a process of its own, with its own window.
function Start-App([string]$Root, [string[]]$Options) {
    $c = Get-AppCommand $Root (ConvertTo-OptionText $Options)
    $how = @{}
    if ($c.Arguments) { $how.ArgumentList = $c.Arguments }
    if ($c.File -like '*powershell.exe') { $how.WindowStyle = 'Hidden' }
    Start-Process $c.File @how
}

# Opens a file, shortcut or address the way a double-click does. From an administrator's window, what it starts
# would be administrator too; the desktop (explorer.exe) starts it as you.
function Open-AsUser([string]$Path) {
    if (Test-IsAdmin) { Start-Process explorer.exe -ArgumentList "`"$Path`"" } else { Start-Process $Path }
}

# Opens a page this tool wrote. Only a page: where it is comes from files that any program of yours can change, and
# this window may be running as administrator.
function Open-Report([string]$Path) { if ($Path -match '\.html?$' -and (Test-Path -LiteralPath $Path)) { Open-AsUser $Path } }

# After an update (the installer runs update.ps1 -AfterInstall): what an older version set up for this copy starts
# it the way this version does. Only what is there; nothing new is added.
function Update-OwnSetup([string]$Root) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task -and (Test-AppCommand "$(@($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ')" $Root)) {
        # Only what it starts: its days, its account and whether it's switched off stay.
        $c = Get-AppCommand $Root '-Unattended'
        if (@($task.Actions)[0].Execute -ne $c.File -or @($task.Actions)[0].Arguments -ne $c.Arguments) {
            Set-ScheduledTask -TaskName $TaskName -Action (New-ScheduledTaskAction -Execute $c.File -WorkingDirectory $Root -Argument $c.Arguments) | Out-Null
        }
        # Before 1.3.0 Windows ended a run when the charger was unplugged, maybe in the middle of an installation.
        if ($task.Settings.StopIfGoingOnBatteries) {
            $task.Settings.StopIfGoingOnBatteries = $false
            Set-ScheduledTask -TaskName $TaskName -Settings $task.Settings | Out-Null
        }
    }
    foreach ($which in 'Desktop', 'Tray') {
        $path = (Get-ShortcutPaths)[$which]
        if (Test-OwnShortcut $path $Root) { Set-Shortcut $which $Root -NoStart }
    }
    # The window kept ready is still the version from before.
    Stop-StandbyWindow
    [void](Start-StandbyWindow $Root)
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

# "-Only a,b" can arrive as one string through update.cmd, so split on commas.
function Split-StepPatterns([string[]]$Value) {
    @($Value | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Waits for Enter, except in an unattended run (nobody is there to press it) and one shown in a window.
function Wait-ForUser([string]$Prompt) {
    if (-not $Run.Unattended -and -not $Run.Windowed) { Read-Host $Prompt | Out-Null }
}

# Default settings. settings.psd1 overrides any of them; document new ones there too.
function Get-DefaultSettings {
    @{
        LogRetentionMonths       = 6
        CompressLogsAfterMonths  = 2
        TempFileAgeDays          = 7
        RecycleBinAgeDays        = 30
        ClearPackageCaches       = $true
        RestorePointMaxGB        = 5
        MinFreeSpaceGB           = 10
        RequireACPower           = $false
        MinBatteryPercent        = 50
        LightRunOnBattery        = $true
        RestorePointBeforeChanges = $true
        AllowMeteredConnection   = $false
        CancelIfRestartPending   = $false
        StepTimeoutMinutes       = 60
        StepTimeouts             = @{}
        DiskDropWarnGB           = 5
        DiskForecastDays         = 30
        WaitWhileInUse           = $true
        WaitWhileInUseMinutes    = 120
        MorningSummary           = 'changes'
        RetryOnNetworkError      = $true
        NetworkRetryDelaySeconds = 60
        ParallelChecks           = 4
        DisabledSteps            = @()
        ExtraSteps               = @()
        WingetExclude            = @()
        CheckInstallerSigners    = $true
        WingetFailStreak         = 3
        KeepPackages             = @()
        UpdateBrowsers           = $true
        WindowsUpdateSkipDrivers = $false
        WindowsUpdateSkipKBs     = @()
        DriverBackupsToKeep      = 2
        DriverBackupsMaxGB       = 10
        DriverBackupsCompress    = $true
        DriverBackupsSkipGraphics = $false
        RemoveOldDrivers         = $false
        SelfUpdate               = 'pull'
        UnusedAppDays            = 90
        UnusedAppsIgnore         = @()
        DownloadsOldDays         = 90
        DuplicateFilesEveryDays  = 7
        BackupMaxAgeDays         = 30
        ListOptionalUpdates      = $true
        DefenderScanEveryDays    = 7
        CheckTasksAndServices    = $true
        CheckHostsAndDns         = $true
        CheckWindowsFeatures     = $true
        LeftoversMinMB           = 50
        CheckBrowserExtensions   = $true
        CheckNetwork             = $true
        CheckTemperatures        = $true
        CheckSleepWake           = $true
        CertificateWarnDays      = 30
        GraphicsDriverMaxAgeDays = 365
        BiosMaxAgeDays           = 730
        BoardDriverMaxAgeDays    = 365
        StoreWaitWarnDays        = 7
        UpgradeAllPipPackages    = $true
        UpgradeNodeToLts         = $true
        DockerPruneAll           = $false
        SystemFileCheckEveryDays = 30
        MaxDaysWithoutRestart    = 14
        LargeFolderReportBelowGB = 30
        TrackFolderGrowth        = $true
        FolderGrowthMinGB        = 1
        SaveAppLists             = $true
        RestartWhenNeeded        = 'never'
        RestartDelayMinutes      = 10
        ScheduleDays             = @('Sunday')
        ScheduleTime             = '03:00'
        QuietHours               = '22:00-07:00'
        ScheduleWakePC           = $true
        Notifications            = $true
        WriteEventLog            = $true
        PushNotifyUrl            = ''
        PushNotifyWhen           = 'problems'
        WeeklyDigest             = 'Monday'
        HealthDropAlert          = 10
        SuggestNewSteps          = $true
        IgnoredSuggestions       = @()
    }
}

# Returns the defaults merged with settings.psd1, then settings.local.psd1 (each if it exists and
# can be read). settings.local.psd1 is not committed: it's for private values such as PushNotifyUrl.
# Settings files are checked as they are read (Test-SettingValue in lib\Settings.ps1): a value that
# doesn't fit keeps the one before it (settings.psd1's, or the default). What was wrong is left in
# $SettingProblems, for update.ps1 to show and put in the report.
function Read-Settings([string]$Path, [string]$LocalPath) {
    $settings = Get-DefaultSettings
    $script:SettingProblems = @()
    $script:SettingsUnreadable = $null   # why a file couldn't be read at all: a run doesn't start then
    foreach ($p in @($Path, $LocalPath)) {
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
        $file = Split-Path $p -Leaf
        $mistakes = $null; $fromFile = $null
        try {
            # What Import-PowerShellDataFile does, which takes several times as long to get going.
            $parsed = [Management.Automation.Language.Parser]::ParseFile($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p), [ref]$null, [ref]$mistakes)
            if (-not $mistakes.Count) { $fromFile = $parsed.Find({ $args[0] -is [Management.Automation.Language.HashtableAst] }, $false).SafeGetValue() }
        } catch { }
        if ($null -eq $fromFile) {
            # Not PowerShell's own message: that can quote the file, and so a private address in it.
            $where = if ($mistakes) { "there is a mistake in line $($mistakes[0].Extent.StartLineNumber), maybe a missing quote" } else { 'something in it is not a plain value, maybe text without quotes' }
            $script:SettingProblems += "Couldn't read $file ($where) - its settings are ignored."
            $script:SettingsUnreadable = "Your settings can't be read: ${file}, $where."
            continue
        }
        foreach ($k in $fromFile.Keys) {
            # Most are as they were: nothing to check.
            $value = $fromFile[$k]
            if (($value -is [bool] -or $value -is [int] -or $value -is [string]) -and $value.Equals($settings[$k])) { continue }
            if (-not $settings.ContainsKey($k)) {
                $near = Get-ClosestSettingName $k
                $script:SettingProblems += "${file}: unknown setting '$k' ignored$(if ($near) { " (did you mean ${near}?)" })."
            } elseif ($why = Test-SettingValue $k $fromFile[$k]) {
                $script:SettingProblems += "${file}: $k $why - using $(ConvertTo-SettingText $settings[$k]) instead."
            } else {
                $settings[$k] = $fromFile[$k]
            }
        }
    }
    # "Keep for ever" as 99999 would be a date before there were any: 100 years does it too.
    foreach ($k in 'LogRetentionMonths', 'CompressLogsAfterMonths') { if ($settings[$k] -gt 1200) { $settings[$k] = 1200 } }
    foreach ($k in @($settings.Keys)) { if ($settings[$k] -is [int] -and $settings[$k] -gt 36500 -and $k -match 'Days$') { $settings[$k] = 36500 } }
    $settings
}

# ----- Scheduled runs (update.cmd -Schedule / -Unschedule) -----

$TaskName = 'Update Windows (update-windows)'

# Whether these windows run as another account than the one signed in (a standard user who gave an
# administrator's password). Not known (no desktop, an error) counts as the same one.
function Test-OtherAccount {
    try {
        $desktop = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$((Get-Process -Id $PID).SessionId)" -ErrorAction Stop | Select-Object -First 1
        if (-not $desktop) { return $false }
        $sid = (Invoke-CimMethod -InputObject $desktop -MethodName GetOwnerSid -ErrorAction Stop).Sid
        [bool]($sid -and $sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
    } catch { $false }
}
function Get-OtherAccountText { "You opened this with another account's password ($env:USERNAME). Updating and cleaning up work, but the schedule, the shortcut, the icon by the clock and the settings would be that account's, not yours. For those, make your own account an administrator first, in Windows Settings > Accounts > Other users." }

# The account that set up the scheduled runs, when that is another one than this: there is one schedule for the whole
# PC, and it runs while that account is signed in. $null otherwise.
function Get-OtherTaskOwner {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $task) { return $null }
    $id = "$($task.Principal.UserId)"
    try {
        $sid = if ($id -like 'S-1-*') { $id } else { (New-Object Security.Principal.NTAccount $id).Translate([Security.Principal.SecurityIdentifier]).Value }
        if ($sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { ($id -split '\\')[-1] }
    } catch { $null }   # an account that is gone: free to take over
}

# Registers a weekly Task Scheduler task that runs update.ps1 -Unattended as administrator while
# you're signed in (so you see its notification; the run itself is hidden), on ScheduleDays at ScheduleTime.
# Missed runs (PC off) start as soon as possible afterwards; it doesn't start on battery, but one going on isn't cut off.
function Register-UpdateTask([string]$ScriptPath, [hashtable]$Settings) {
    $command = Get-AppCommand (Split-Path $ScriptPath) '-Unattended'
    $action = New-ScheduledTaskAction -Execute $command.File -WorkingDirectory (Split-Path $ScriptPath) -Argument $command.Arguments
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $Settings.ScheduleDays -At $Settings.ScheduleTime
    # Windows PowerShell stores the time in UTC ("...Z"), which drifts by an hour when daylight saving
    # time starts or ends. Without the Z it stays at ScheduleTime local time all year.
    $trigger.StartBoundary = (Get-Date $Settings.ScheduleTime).ToString('yyyy-MM-ddTHH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
    $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Highest
    $options = New-ScheduledTaskSettingsSet -DontStopIfGoingOnBatteries -StartWhenAvailable -RunOnlyIfNetworkAvailable -WakeToRun:([bool]$Settings.ScheduleWakePC) `
        -ExecutionTimeLimit (New-TimeSpan -Hours 8) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $options `
        -Description 'Runs update-windows (update.ps1) unattended.' -Force | Out-Null
}

function Unregister-UpdateTask {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        $true
    } else { $false }
}

# One line about the scheduled task, for -List and -Schedule.
# The scheduled task: @{ State; Next; Last (dates); Result }, or $null when there is none. Asked of Task Scheduler
# directly: the menu does this every few seconds, and Get-ScheduledTask and Get-ScheduledTaskInfo take almost a second.
function Get-UpdateTask([string]$Name = $TaskName) {
    try {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $task = $service.GetFolder('\').GetTask($Name)
        @{ State = @('Unknown', 'Disabled', 'Queued', 'Ready', 'Running')[[int]$task.State]; Next = [datetime]$task.NextRunTime; Last = [datetime]$task.LastRunTime; Result = $task.LastTaskResult }
    } catch { $null }
}

function Get-UpdateTaskStatus {
    $task = Get-UpdateTask
    if (-not $task) { return 'Not scheduled: runs start only when you start them. To change that: Update Windows > This tool > Scheduled runs.' }
    $line = "Scheduled: $($task.State)"
    if ($task.Next.Year -gt 2000) { $line += ", next run $($task.Next.ToString('ddd yyyy-MM-dd HH:mm'))" }
    if ($task.Last.Year -gt 2000) { $line += ", last run $($task.Last.ToString('yyyy-MM-dd HH:mm')) (result $($task.Result))" }
    $line
}

# ----- The window kept ready -----
#
# Loading PowerShell and WPF takes seconds, and Windows asks for admin rights each time. So a hidden main window can
# wait, loaded (Show-StandbyWindow in lib\Menu.ps1): a task starts it at sign-in, as administrator, and again after the
# window was closed. The task being there is what switches this on.

$StandbyTaskName = 'Update Windows ready window (update-windows)'

# This copy's task (as Task Scheduler's own object), or $null.
function Get-StandbyTask([string]$Root) {
    try {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $task = $service.GetFolder('\').GetTask($StandbyTaskName)
        $does = $task.Definition.Actions.Item(1)
        if (Test-AppCommand "$($does.Path) $($does.Arguments)" $Root) { $task }
    } catch { $null }
}
function Register-StandbyTask([string]$Root) {
    $command = Get-AppCommand $Root '-Standby'
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
    $trigger.Delay = 'PT30S'   # signing in is busy enough
    # (Priority: a task's own is below normal, and the window would stay that slow.)
    $options = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Priority 5 -ExecutionTimeLimit ([timespan]::Zero) -MultipleInstances Parallel
    Register-ScheduledTask -TaskName $StandbyTaskName -Trigger $trigger -Settings $options `
        -Action (New-ScheduledTaskAction -Execute $command.File -WorkingDirectory $Root -Argument $command.Arguments) `
        -Principal (New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest) `
        -Description 'Keeps the window of Update Windows loaded and hidden, so that it opens at once.' -Force -ErrorAction Stop | Out-Null
}
function Unregister-StandbyTask([string]$Root) {
    if (Get-StandbyTask $Root) { Unregister-ScheduledTask -TaskName $StandbyTaskName -Confirm:$false -ErrorAction Stop }
    Stop-StandbyWindow
}
# Starts it in a moment, when it's switched on ($true). One that finds another main window ends by itself.
function Start-StandbyWindow([string]$Root) {
    $task = Get-StandbyTask $Root
    if ($task) { try { [void]$task.Run($null); return $true } catch { Write-WindowError 'Window kept ready' $_ } }
}

# ----- Restarting after the run (RestartWhenNeeded) -----

# 'never': only tell; 'ask': ask (unattended runs only tell); 'auto': restart after
# RestartDelayMinutes, which can be cancelled with "shutdown /a".
function Invoke-RestartIfNeeded([bool]$Needed, [hashtable]$Settings, [bool]$Unattended) {
    if (-not $Needed) { return }
    $mode = "$($Settings.RestartWhenNeeded)".ToLower()
    if ($mode -eq 'auto') {
        $minutes = [math]::Max(1, [int]$Settings.RestartDelayMinutes)
        shutdown.exe /r /t ($minutes * 60) /d p:2:17 /c "Updates were installed. Windows restarts in $minutes minute(s) to finish them. To cancel, run: shutdown /a"
        Write-Host "Restarting in $minutes minute(s). To cancel, run:  shutdown /a" -ForegroundColor Yellow
    } elseif ($mode -eq 'ask' -and -not $Unattended -and -not $Run.Windowed) {   # the run's window has a button for it
        $answer = Read-Host 'A restart is needed to finish installing updates. Restart now? (y/N)'
        if ($answer -match '^(y|yes)$') { Wait-AppInstaller; shutdown.exe /r /t 5 /d p:2:17 /c 'Restarting to finish installing updates.' }
    } else {
        Write-Host 'Restart when convenient to finish installing updates.' -ForegroundColor Yellow
    }
}

# Only one run at a time: two runs would block each other's installers.
function Enter-SingleRun {
    $script:runMutex = New-Object System.Threading.Mutex($false, 'Global\UpdateWindowsScript')
    try {
        if ($script:runMutex.WaitOne(0)) { return $true }
        # Held open it would look like a run going on for as long as this window is there.
        $script:runMutex.Dispose(); $script:runMutex = $null
        return $false
    } catch {
        # The previous run crashed without releasing the lock; it's ours now.
        if ($_.Exception.InnerException -is [System.Threading.AbandonedMutexException]) { return $true }
        throw
    }
}

function Exit-SingleRun {
    if ($script:runMutex) { $script:runMutex.ReleaseMutex(); $script:runMutex.Dispose(); $script:runMutex = $null }
}

# Keeps the PC from sleeping while the script runs (the display may still turn off).
function Start-KeepAwake {
    if (-not ('Win32.Power' -as [type])) {
        Add-Type -Namespace Win32 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
    }
    $ES_CONTINUOUS = [uint32]2147483648; $ES_SYSTEM_REQUIRED = [uint32]1
    [void][Win32.Power]::SetThreadExecutionState($ES_CONTINUOUS -bor $ES_SYSTEM_REQUIRED)
}

function Stop-KeepAwake {
    if ('Win32.Power' -as [type]) { [void][Win32.Power]::SetThreadExecutionState([uint32]2147483648) }
}

# A click in the console window starts a text selection ("Select" in the title bar), and
# while it lasts every program writing to the window is paused - the run looks stuck.
# Turns that off (QuickEdit mode) until Restore-ConsoleInput. Does nothing without a console.
function Disable-QuickEdit {
    if (-not ('Win32.ConsoleMode' -as [type])) {
        Add-Type -Namespace Win32 -Name ConsoleMode -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@
    }
    $handle = [Win32.ConsoleMode]::GetStdHandle(-10)   # standard input
    $mode = [uint32]0
    if (-not [Win32.ConsoleMode]::GetConsoleMode($handle, [ref]$mode)) { return }
    $script:savedConsoleMode = $mode
    $ENABLE_QUICK_EDIT_MODE = [uint32]0x40; $ENABLE_EXTENDED_FLAGS = [uint32]0x80
    [void][Win32.ConsoleMode]::SetConsoleMode($handle, ($mode -band -bnot $ENABLE_QUICK_EDIT_MODE) -bor $ENABLE_EXTENDED_FLAGS)
}

# Gives the programs a run starts an empty input: in a hidden window nobody can answer a question, and one would wait
# for the answer until the step's time is up. Only for this process, which reads nothing itself then.
function Disable-ConsoleInput {
    try {
        if (-not ('Win32.ConsoleInput' -as [type])) {
            Add-Type -Namespace Win32 -Name ConsoleInput -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool SetStdHandle(int which, IntPtr handle);'
        }
        $file = Join-Path $Run.LogRoot 'state\no-input.txt'
        New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
        [IO.File]::WriteAllText($file, '')
        $script:noInput = [IO.File]::Open($file, 'Open', 'Read', [IO.FileShare]'ReadWrite, Inheritable')   # stays open
        [void][Win32.ConsoleInput]::SetStdHandle(-10, $script:noInput.SafeFileHandle.DangerousGetHandle())
    } catch { Write-Host "Programs could still wait for an answer: $_" }
}
function Restore-ConsoleInput {
    if ($null -eq $script:savedConsoleMode) { return }
    [void][Win32.ConsoleMode]::SetConsoleMode([Win32.ConsoleMode]::GetStdHandle(-10), $script:savedConsoleMode)
    $script:savedConsoleMode = $null
}

# Facts about the PC that decide whether a run makes sense. Test-Preflight judges them;
# the tests pass in made-up values instead.
# $Tries: how often to look for the internet, half a minute apart: a PC that just woke up may not be connected yet.
function Get-PreflightState([int]$Tries = 1) {
    $state = @{
        Internet          = $null   # $null = OK, otherwise what's wrong
        FreeGB            = [math]::Round((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB, 1)
        HasBattery        = $false
        OnBattery         = $false
        BatteryPercent    = 100
        Metered           = $false
        RestartPending    = Test-RestartPending
        UpdateServiceOff  = $false
        InstallerRunning  = $false
    }

    $oldPref = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'
    try {
        for ($try = 1; $try -le $Tries; $try++) {
            if ($try -gt 1) { Start-Sleep -Seconds 30 }
            try {
                # Windows' own connectivity check address.
                $r = Invoke-WebRequest 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 15
                $state.Internet = if ($r.Content -notmatch 'Microsoft Connect Test') { 'blocked' }
            } catch { $state.Internet = $_.Exception.Message }
            if (-not $state.Internet) { break }
        }
    } finally { $ProgressPreference = $oldPref }

    try {
        Add-Type -AssemblyName System.Windows.Forms
        $power = [System.Windows.Forms.SystemInformation]::PowerStatus
        $state.HasBattery = $power.BatteryChargeStatus -ne [System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery
        if ($state.HasBattery) {
            $state.OnBattery = $power.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Offline
            $state.BatteryPercent = [int]($power.BatteryLifePercent * 100)
        }
    } catch { }

    try {
        $null = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
        $conn = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
        if ($conn) { $state.Metered = "$($conn.GetConnectionCost().NetworkCostType)" -notin 'Unrestricted', 'Unknown' }
    } catch { }

    $wu = Get-Service wuauserv -ErrorAction SilentlyContinue
    $state.UpdateServiceOff = [bool]($wu -and "$($wu.StartType)" -eq 'Disabled')

    # Held by Windows Installer while an MSI installation is running.
    $m = $null
    if ([System.Threading.Mutex]::TryOpenExisting('Global\_MSIExecute', [ref]$m)) { $state.InstallerRunning = $true; $m.Dispose() }
    $state
}

# Problems cancel the run; warnings are shown and the run goes on. LowSpace: cancelled for lack of
# disk space. -CheckOnly (update.cmd -Check installs nothing): only the internet connection matters.
# -CleanupOnly: nothing stands in the way of freeing space, least of all too little of it.
function Test-Preflight([hashtable]$Settings, [hashtable]$State = (Get-PreflightState), [switch]$CheckOnly, [switch]$CleanupOnly) {
    $problems = @(); $warnings = @()
    if ($CleanupOnly) { return @{ Problems = $problems; Warnings = $warnings; LowSpace = $false; OnBattery = [bool]$State.OnBattery } }

    if ($State.Internet -eq 'blocked') { $problems += 'The internet connection looks blocked (sign-in page or proxy?).' }
    elseif ($State.Internet) { $problems += "No internet connection ($($State.Internet))." }
    if ($CheckOnly) { return @{ Problems = $problems; Warnings = $warnings; LowSpace = $false } }

    $lowSpace = $State.FreeGB -lt $Settings.MinFreeSpaceGB
    if ($lowSpace) {
        $problems += "Only $($State.FreeGB) GB free on $env:SystemDrive (need $($Settings.MinFreeSpaceGB) GB). Free up space, or lower ""Free space needed on C:"" in Settings."
    }

    if ($State.OnBattery) {
        if ($Settings.RequireACPower) {
            $problems += 'Running on battery. Plug in the charger, or turn off "Only when plugged in" in Settings.'
        } elseif ($State.BatteryPercent -lt $Settings.MinBatteryPercent) {
            $problems += "Battery at $($State.BatteryPercent)% (need $($Settings.MinBatteryPercent)% when not plugged in). Plug in the charger, or lower ""Battery needed"" in Settings."
        } else {
            $warnings += "Running on battery ($($State.BatteryPercent)%). Keep the charger nearby - Windows updates can take a while."
        }
    }

    if ($State.Metered) {
        if ($Settings.AllowMeteredConnection) { $warnings += 'The connection is metered - updates can download several GB.' }
        else { $problems += 'The connection is metered (e.g. a phone hotspot). Updates can download several GB. To run anyway, turn on "Run on a metered connection" in Settings.' }
    }

    if ($State.RestartPending) {
        if ($Settings.CancelIfRestartPending) { $problems += 'A restart is pending from earlier updates. Restart first, or turn off "Cancel when a restart is waiting" in Settings.' }
        else { $warnings += 'A restart is pending from earlier updates - some updates may wait until after it.' }
    }

    if ($State.UpdateServiceOff) { $warnings += 'The Windows Update service is disabled, so the Windows Update step will fail.' }
    if ($State.InstallerRunning) { $warnings += 'Another installation is running - some installers may wait for it or fail.' }

    if ($State.OnBattery -and $Settings.LightRunOnBattery -and -not $problems.Count) {
        $warnings += 'On battery: the heavy checks (Defender scan, duplicate files, system file check) wait for a run on the charger.'
    }
    @{ Problems = $problems; Warnings = $warnings; LowSpace = $lowSpace; OnBattery = [bool]$State.OnBattery }
}

# Toast XML. $OpenPath (optional): a file that opens when the notification is clicked.
function New-ToastXml([string]$Title, [string]$Body, [string]$OpenPath, [string]$OpenText = 'Open report') {
    $t = [Security.SecurityElement]::Escape($Title)
    $b = [Security.SecurityElement]::Escape($Body)
    if ($OpenPath) {
        $uri = [Security.SecurityElement]::Escape(([Uri]$OpenPath).AbsoluteUri)
        "<toast activationType=`"protocol`" launch=`"$uri`"><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual>" +
        "<actions><action content=`"$([Security.SecurityElement]::Escape($OpenText))`" activationType=`"protocol`" arguments=`"$uri`"/></actions></toast>"
    } else {
        "<toast><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual></toast>"
    }
}

# Whether $Now is in QuietHours ('22:00-07:00'; it may run past midnight). False when it's ''.
function Test-QuietHours([string]$Range, [datetime]$Now = (Get-Date)) {
    if ($Range -notmatch '^(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$') { return $false }
    $from = [int]$Matches[1] * 60 + [int]$Matches[2]; $to = [int]$Matches[3] * 60 + [int]$Matches[4]
    $m = $Now.Hour * 60 + $Now.Minute
    if ($from -eq $to) { return $false }
    if ($from -lt $to) { $m -ge $from -and $m -lt $to } else { $m -ge $from -or $m -lt $to }
}

# True when a scheduled run's notifications should wait (QuietHours); the morning summary shows
# the results once you're back.
function Test-NotificationsQuiet {
    [bool]($Run -and $Run.Unattended -and $Run.Settings -and (Test-QuietHours "$($Run.Settings.QuietHours)"))
}

# Shows a Windows notification. Never fails the run if notifications are unavailable. A scheduled
# run in QuietHours shows none.
function Show-Toast([string]$Title, [string]$Body, [string]$OpenPath, [string]$OpenText = 'Open report') {
    if (Test-NotificationsQuiet) { Write-Host "(Quiet hours $($Run.Settings.QuietHours): no notification now - the results are shown when you're back.)"; return }
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml((New-ToastXml $Title $Body $OpenPath $OpenText))
        # Shown as coming from Windows PowerShell.
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch {
        Write-Host "(Couldn't show a notification: $_)"
    }
}

# ----- update-windows: links (the report's Go back links, the health alert) -----

# Makes Windows open update-windows: links with update.ps1 -Link, for this user only (no admin
# rights needed). Does nothing when it's already set up for $ScriptPath.
function Register-LinkHandler([string]$ScriptPath) {
    $key = 'HKCU:\Software\Classes\update-windows'
    $app = Get-AppCommand (Split-Path $ScriptPath) '-Link "%1"'
    $command = "`"$($app.File)`" $($app.Arguments)"
    $now = (Get-ItemProperty -LiteralPath "$key\shell\open\command" -ErrorAction SilentlyContinue).'(default)'
    if ($now -eq $command) { return }
    New-Item -Path "$key\shell\open\command" -Force | Out-Null
    Set-ItemProperty -LiteralPath $key -Name '(default)' -Value 'URL:Update Windows'
    Set-ItemProperty -LiteralPath $key -Name 'URL Protocol' -Value ''
    Set-ItemProperty -LiteralPath "$key\shell\open\command" -Name '(default)' -Value $command
}

# ----- Removing it from this PC (uninstall.cmd) -----

# Whether the Event Log has the source runs write to ("UpdateWindows"; see lib\Alerts.ps1).
function Test-EventSource([string]$Source) {
    try { [Diagnostics.EventLog]::SourceExists($Source) } catch { $false }
}

# The running copies of this script that stay open: the tray icon and the morning summary's waiter, and with
# -Windows its windows.
function Get-ScriptProcesses([string]$ScriptPath, [switch]$Windows) {
    $which = if ($Windows) { ' -(Tray|MorningSummary|Standby|Window|Menu|Settings|EditSettings)\b' } else { ' -(Tray|MorningSummary)\b' }
    @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessId -ne $PID -and "$($_.CommandLine)".IndexOf($ScriptPath, [StringComparison]::OrdinalIgnoreCase) -ge 0 -and "$($_.CommandLine)" -match $which
    })
}

# What this script has set up on the PC, outside its folder: @{ Kind; Label; Target } for each that's
# there. Kinds: Task, Process, Shortcut, Link, EventSource.
function Get-UninstallItems([string]$Root) {
    $script = Join-Path $Root 'update.ps1'
    # Only what belongs to this copy: another one may have its own schedule and shortcuts.
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task -and (Test-AppCommand "$(@($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ')" $Root)) {
        [pscustomobject]@{ Kind = 'Task'; Label = "The scheduled runs (Task Scheduler: $TaskName)"; Target = $TaskName }
    }
    if (Get-StandbyTask $Root) { [pscustomobject]@{ Kind = 'Standby'; Label = "The window kept ready (Task Scheduler: $StandbyTaskName)"; Target = $Root } }
    foreach ($p in Get-ScriptProcesses $script) {
        $what = if ("$($p.CommandLine)" -match ' -Tray\b') { 'The tray icon' } else { 'The morning summary, waiting for someone to be back' }
        [pscustomobject]@{ Kind = 'Process'; Label = "$what (running now)"; Target = $p.ProcessId }
    }
    $shortcuts = Get-ShortcutPaths
    if (Test-OwnShortcut $shortcuts.Desktop $Root) { [pscustomobject]@{ Kind = 'Shortcut'; Label = "The 'Update Windows' shortcut on the desktop"; Target = $shortcuts.Desktop } }
    if (Test-OwnShortcut $shortcuts.Tray $Root) { [pscustomobject]@{ Kind = 'Shortcut'; Label = 'The tray icon at sign-in (a shortcut in the Startup folder)'; Target = $shortcuts.Tray } }
    # Only when it opens this copy, not another one somewhere else.
    $command = (Get-ItemProperty -LiteralPath 'HKCU:\Software\Classes\update-windows\shell\open\command' -ErrorAction SilentlyContinue).'(default)'
    if (Test-AppCommand "$command" $Root) {
        [pscustomobject]@{ Kind = 'Link'; Label = "The reports' Go back links (update-windows: links)"; Target = 'HKCU:\Software\Classes\update-windows' }
    }
    if (Test-EventSource $EventSource) {
        [pscustomobject]@{ Kind = 'EventSource'; Label = "The Event Log source '$EventSource' (its past entries stay in the log)"; Target = $EventSource }
    }
}

# Removes one item from Get-UninstallItems. Returns $null when done, or why it couldn't.
function Remove-UninstallItem($Item) {
    try {
        switch ($Item.Kind) {
            'Task' { [void](Unregister-UpdateTask) }
            'Standby' { Unregister-StandbyTask $Item.Target }
            'Process' { Stop-Process -Id $Item.Target -Force -ErrorAction Stop }
            'Shortcut' { Remove-Item -LiteralPath $Item.Target -Force -ErrorAction Stop }
            'Link' { Remove-Item -LiteralPath $Item.Target -Recurse -Force -ErrorAction Stop }
            'EventSource' { Remove-EventLog -Source $Item.Target -ErrorAction Stop }
        }
        $null
    } catch { "$_" }
}

# update.cmd -Uninstall (uninstall.cmd): lists what's set up, removes it when you say so, then
# offers to move the logs folder to the Recycle Bin. The script's own folder is left for you to delete.
# $Quiet: from the installer's uninstaller, which asks itself: no questions, and the logs stay.
function Invoke-Uninstall([string]$Root, [string]$LogRoot, [switch]$Quiet) {
    if (Test-RunInProgress) { Write-Host 'An update run is going on. Let it finish first.' -ForegroundColor Yellow; return }
    $items = @(Get-UninstallItems $Root)
    if ($items.Count) {
        Write-Host 'Update Windows has set up these on this PC:'
        foreach ($i in $items) { Write-Host "  - $($i.Label)" }
        Write-Host ''
        if (-not $Quiet -and (Read-Host 'Remove them? (y/N)') -notmatch '^y') { Write-Host 'Nothing was removed.'; return }
        foreach ($i in $items) {
            $problem = Remove-UninstallItem $i
            if ($problem) { Write-Host "  Couldn't remove: $($i.Label) - $problem" -ForegroundColor Yellow }
            else { Write-Host "  Removed: $($i.Label)" -ForegroundColor Green }
        }
    } else {
        Write-Host 'Nothing is set up outside this folder (no schedule, shortcuts, tray icon, links or Event Log source).'
    }
    if ($Quiet) {
        # The program goes too: a window left open would have buttons that start what is gone.
        foreach ($p in Get-ScriptProcesses (Join-Path $Root 'update.ps1') -Windows) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
        return
    }
    if (Test-Path -LiteralPath $LogRoot) {
        Write-Host ''
        $size = Format-Size (Get-RunDataSize @(Get-Item -LiteralPath $LogRoot))
        if ((Read-Host "Also move the logs folder ($LogRoot, ${size}: reports, history, app lists and driver backups) to the Recycle Bin? (y/N)") -match '^y') {
            if (Clear-RunData @(Get-Item -LiteralPath $LogRoot)) { Write-Host "  Some of it is in use and stayed: $LogRoot" -ForegroundColor Yellow }
            else { Write-Host '  Moved to the Recycle Bin.' -ForegroundColor Green }
        }
    }
    Write-Host ''
    Write-Host "To finish, delete this folder: $Root" -ForegroundColor Cyan
    if (Test-Path -LiteralPath (Get-LocalSettingsPath $Root)) { Write-Host 'Your own settings are in settings.local.psd1 there; keep a copy if you may want them again.' }
}

# ----- Doctor (update.cmd -Doctor) -----

# Quick checks of what runs depend on, each @{ Status = 'ok' | 'warn' | 'fail'; Check; Detail (what
# to do when it isn't ok) }. $Problems: the settings files' problems (Read-Settings). $Online: a
# scriptblock that returns $null when the internet works, else why not (tests replace it).
function Get-DoctorChecks([hashtable]$Settings, [string]$LogRoot, [string[]]$Problems = @(), [scriptblock]$Online) {
    $row = { param($s, $c, $d) [pscustomobject]@{ Status = $s; Check = $c; Detail = $d } }
    if (-not $Online) {
        $Online = {
            try {
                $r = [Net.WebRequest]::Create('https://cdn.winget.microsoft.com/cache/source.msix'); $r.Method = 'HEAD'; $r.Timeout = 10000
                $r.GetResponse().Close(); $null
            } catch { "$($_.Exception.InnerException.Message)".Trim() + "$(if (-not $_.Exception.InnerException) { $_.Exception.Message })" }
        }
    }

    if (Test-IsAdmin) { & $row 'ok' 'Administrator' 'running as administrator' }
    else { & $row 'ok' 'Administrator' 'not now - fine: a run asks for it by itself' }

    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $winget) {
        & $row 'fail' 'winget' 'not found - install "App Installer" from the Microsoft Store'
    } else {
        $version = "$(winget --version 2>$null)".Trim()
        $sources = @(winget source list 2>$null | Out-String -Stream)
        $global:LASTEXITCODE = 0
        $missing = @('winget', 'msstore' | Where-Object { -not ($sources -match "^$_\s") })
        if ($missing.Count) { & $row 'warn' 'winget' "$version, missing source(s): $($missing -join ', ') - run: winget source reset --force (as administrator)" }
        else { & $row 'ok' 'winget' "$version, sources winget and msstore" }
    }

    $why = & $Online
    if ($why) { & $row 'fail' 'Internet' "can't reach winget's servers ($why)" } else { & $row 'ok' 'Internet' "reaches winget's servers" }

    $task = Get-UpdateTaskStatus
    if ($task -like 'Not scheduled*') { & $row 'ok' 'Schedule' $task }
    elseif ($task -match 'result (\d+)\)' -and $Matches[1] -notin '0', '267009', '267011') { & $row 'warn' 'Schedule' "$task - the last scheduled run ended with an error; see its report" }
    else { & $row 'ok' 'Schedule' $task }

    if ($Problems.Count) { & $row 'warn' 'Settings' ($Problems -join ' ') } else { & $row 'ok' 'Settings' 'settings.psd1 and settings.local.psd1 read without problems' }

    $drive = Get-PSDrive $env:SystemDrive.TrimEnd(':') -ErrorAction SilentlyContinue
    if ($drive) {
        $free = [math]::Round($drive.Free / 1GB, 1)
        if ($free -lt $Settings.MinFreeSpaceGB) { & $row 'fail' 'Free space' "$free GB free on $env:SystemDrive - runs are cancelled below $($Settings.MinFreeSpaceGB) GB; Clean up now in the menu frees some" }
        elseif ($free -lt 2 * $Settings.MinFreeSpaceGB) { & $row 'warn' 'Free space' "$free GB free on $env:SystemDrive - getting close to $($Settings.MinFreeSpaceGB) GB, where runs are cancelled" }
        else { & $row 'ok' 'Free space' "$free GB free on $env:SystemDrive" }
    }

    try {
        New-Item -ItemType Directory -Force -Path $LogRoot -ErrorAction Stop | Out-Null
        $probe = Join-Path $LogRoot ".doctor-$PID.tmp"
        Set-Content -LiteralPath $probe -Value 'x' -ErrorAction Stop; Remove-Item -LiteralPath $probe -Force
        & $row 'ok' 'Logs folder' "$LogRoot can be written to"
    } catch { & $row 'fail' 'Logs folder' "can't write to $LogRoot ($($_.Exception.Message))" }

    if (Test-RunInProgress) { & $row 'warn' 'Runs' 'a run is going on now - another one waits until it ends' }
    if (Test-RestartPending) { & $row 'warn' 'Restart' 'Windows is waiting for a restart - some updates only finish after one' }
    & $row 'ok' 'Version' "Update Windows $(Get-AppVersion)$(if (Test-Installed) { ', installed' } else { ", in $AppRoot" })"
    & $row 'ok' 'PowerShell' "Windows PowerShell $($PSVersionTable.PSVersion)"
}

# Prints the Doctor's checks: one line each, what to do under the ones that aren't OK.
function Show-DoctorReport($Checks) {
    $colour = @{ ok = 'Green'; warn = 'Yellow'; fail = 'Red' }
    $label = @{ ok = 'OK  '; warn = 'LOOK'; fail = 'FIX ' }
    foreach ($c in @($Checks)) {
        Write-Host "$($label[$c.Status]) " -ForegroundColor $colour[$c.Status] -NoNewline
        Write-Host ("{0,-14} {1}" -f $c.Check, $c.Detail)
    }
    $bad = @($Checks | Where-Object Status -ne 'ok')
    Write-Host ''
    Write-Host $(if ($bad.Count) { "$($bad.Count) thing(s) to look at." } else { 'All good.' })
}
