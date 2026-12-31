# Settings for update.ps1. Easiest: double-click settings.cmd to change them in a window.
# Delete a line to use its default.
# For private values (PushNotifyUrl), create settings.local.psd1 next to this file with just those
# lines inside @{ }. It overrides this file and is not committed to git.
@{
    # ----- Schedule (run enable-schedule.cmd after changing these) -----

    # Days and time for the scheduled unattended run (all seven days = every day). It runs while you're signed in; if the PC was
    # off at that time, it runs as soon as possible afterwards. It doesn't start on battery.
    ScheduleDays             = @('Sunday')
    ScheduleTime             = '03:00'
    # Wake the PC from sleep for the scheduled run.
    ScheduleWakePC           = $true
    # Don't start a scheduled run while the PC is in use (keyboard or mouse used in the last 10
    # minutes, a full-screen app, game or presentation, or the microphone or camera in use): wait,
    # and start anyway after WaitWhileInUseMinutes (0 = don't wait).
    WaitWhileInUse           = $true
    WaitWhileInUseMinutes    = 120
    # When you weren't at the PC as a scheduled run finished, show its results the next time you
    # use it: 'changes' (something was updated, or there was a problem), 'always' or 'never'.
    MorningSummary           = 'changes'
    # No notifications (on the PC or pushed to your phone) from scheduled runs between these times,
    # e.g. '22:00-07:00'; the results are shown when you're back at the PC after them instead (unless
    # MorningSummary is 'never'). The weekly summary's push notification is still sent.
    # '' = notify at any time.
    QuietHours               = '22:00-07:00'

    # ----- Restarting -----

    # When updates need a restart: 'never' (the default: just say so), 'ask' (ask at the end; scheduled runs
    # just say so) or 'auto' (restart after RestartDelayMinutes, at least 1; cancel with "shutdown /a").
    RestartWhenNeeded        = 'never'
    RestartDelayMinutes      = 10

    # ----- Checks before the run -----

    # The run is cancelled if C: has less free space than this, in GB. 0 = never.
    MinFreeSpaceGB           = 10
    # Laptops: cancel when not plugged in at all ($true), or only when the battery is below
    # MinBatteryPercent ($false; 0 there = never).
    RequireACPower           = $false
    # Laptops on battery: leave out the heavy checks (Defender scan, duplicate files, system file
    # check) until a run on the charger.
    LightRunOnBattery        = $true
    # Make a restore point before the menu removes drivers, uninstalls an app, goes back to an
    # older version or repairs Gaming Services (Windows makes at most one a day).
    RestorePointBeforeChanges = $true
    MinBatteryPercent        = 50
    # Run on a metered connection (phone hotspot, capped plan)? Updates can download several GB.
    # $false = the run is cancelled.
    AllowMeteredConnection   = $false
    # Cancel when a restart from earlier updates is still pending ($false = just warn).
    CancelIfRestartPending   = $false

    # ----- What gets updated -----

    # Steps to never run. Parts of names work too, e.g. @('Docker', 'Disk cleanup').
    DisabledSteps            = @()

    # Extra steps to run too, by their whole name, e.g. @('Scoop apps', 'Microsoft Office'). The menu (Update >
    # Extra steps) lists the ones for what this PC has, each with a switch; all are in lib\KnownTools.ps1.
    ExtraSteps               = @()

    # Windows Update: leave out driver updates (e.g. when it keeps offering an old graphics driver),
    # and particular updates by KB number, e.g. @('KB5034441').
    WindowsUpdateSkipDrivers = $false
    WindowsUpdateSkipKBs     = @()
    # Back up the installed drivers before Windows Update (only when they changed since the last
    # backup), keeping this many backups in update-logs\Driver backups\. 0 = no backups.
    DriverBackupsToKeep      = 2
    # And at most this many GB of them: the oldest go first, the newest is always kept. 0 = no limit.
    DriverBackupsMaxGB       = 10
    # Keep each backup as one zip file, about half the size (unzip it before putting drivers back).
    DriverBackupsCompress    = $true
    # Leave the graphics driver and its add-ons out of the backups: often most of their size, and
    # easy to download again from the maker.
    DriverBackupsSkipGraphics = $false
    # Remove the old versions of drivers that Windows keeps after installing newer ones, except the
    # two newest of each ($false = only list them; the menu's "Old driver versions" removes
    # the ones you tick).
    RemoveOldDrivers         = $false

    # winget package IDs to leave on their current version, e.g. @('Microsoft.VisualStudio.2022.Community').
    # They are pinned only while the run upgrades; any pins of your own are left as they are.
    WingetExclude            = @()
    # Before updating a winget app, check who signed its new installer: when it isn't who signed it
    # last time (or isn't validly signed any more), skip it this run with a warning. Each installer
    # is downloaded once more for this.
    CheckInstallerSigners    = $true
    # Warn when a winget app has failed to update this many runs in a row, with what to do. 0 = never.
    WingetFailStreak         = 3
    # Packages to keep on the version they have now, of any kind: winget IDs, npm, pip, Chocolatey
    # and PowerShell Gallery package names, VS Code extension IDs, e.g. @('typescript', 'requests').
    # The menu's "Go back to an older version" can add one when it puts an older version back.
    KeepPackages             = @()

    # Start Chrome's and Edge's own updaters when one is behind (they update without opening; the new
    # version is used once the browser restarts). $false = only say it's behind.
    UpdateBrowsers           = $true

    # Upgrade every outdated pip package for each Python. $false = only pip itself.
    UpgradeAllPipPackages    = $true

    # Docker cleanup removes dangling images and unused build cache. $true also removes stopped
    # containers and unused networks (docker system prune): data saved inside a stopped container is
    # lost; data in volumes stays.
    DockerPruneAll           = $false

    # Move Node.js to the newest LTS major version when it is on an older one. $false = stay on
    # the major version you have.
    UpgradeNodeToLts         = $true

    # This tool itself: 'pull' gets a newer version from GitHub at each run, 'tell' only says there
    # is one, 'never' doesn't check. An installed copy is updated when the run is over; a git clone is
    # pulled, for the next run (when you changed its files, it only says there is one).
    SelfUpdate               = 'pull'

    # ----- Cleanup -----

    # Temp files, Windows Update downloads and crash dumps older than this many days are deleted
    # by "Disk cleanup". 0 = all that aren't in use.
    TempFileAgeDays          = 7
    # Recycle Bin items deleted more than this many days ago are emptied by "Disk cleanup".
    # 0 = leave the Recycle Bin alone.
    RecycleBinAgeDays        = 30
    # Clear package manager download caches (pip, npm, Yarn, Chocolatey, NuGet) in "Disk cleanup".
    ClearPackageCaches       = $true

    # Most space System Restore may use on C:, in GB. When it's full, Windows deletes the oldest
    # restore points. 0 = no restore point at each run.
    RestorePointMaxGB        = 5

    # ----- Health checks -----

    # How often "System file check" (DISM + SFC, 10-30 minutes) runs, in days. 0 = never.
    SystemFileCheckEveryDays = 30
    # Warn when Windows hasn't restarted in this many days. 0 = don't check.
    MaxDaysWithoutRestart    = 14
    # List the biggest folders when C: has less than this many GB free. 0 = never.
    LargeFolderReportBelowGB = 30
    # Measure the folders on every drive each run (a minute or two) and list those that grew by
    # FolderGrowthMinGB or more since the last run; a drop in free space then names them.
    TrackFolderGrowth        = $true
    FolderGrowthMinGB        = 1
    # Warn when a drive has this many GB less free space than at the last run. 0 = don't check.
    DiskDropWarnGB           = 5
    # Warn when, at the rate of the last 30 days, a drive will be below MinFreeSpaceGB within this
    # many days. 0 = don't check. History.html charts each drive's free space over time.
    DiskForecastDays         = 30
    # List the apps not used in this many days, biggest first (from the times Windows last started
    # their programs). 0 = don't check.
    UnusedAppDays            = 90
    # Apps to leave out of that list, whole names or parts, e.g. @('7-Zip'). (Runtimes, shell
    # extensions and anti-cheat services are always left out.) The menu's list can add them.
    UnusedAppsIgnore         = @()
    # List the installers in Downloads for apps that are installed now, and files of 100 MB or more
    # there not changed in this many days. 0 = don't check.
    DownloadsOldDays         = 90
    # Every this many days, look for big files (100 MB or more) stored more than once on your drives.
    # 0 = never.
    DuplicateFilesEveryDays  = 7
    # Warn when nothing backs up your documents: no OneDrive folder backup, no File History and no
    # system image newer than this many days. 0 = don't check.
    BackupMaxAgeDays         = 30
    # List the updates Windows Update has but didn't install (optional drivers and previews).
    ListOptionalUpdates      = $true
    # Every this many days, a Microsoft Defender quick scan (not when another antivirus is in
    # charge). 0 = never.
    DefenderScanEveryDays    = 7
    # List scheduled tasks (outside Windows' own) and services that are new since the last run, and
    # warn about those whose program isn't validly signed.
    CheckTasksAndServices    = $true
    # Warn when the hosts file or the proxy changed, or a DNS server became one that isn't the
    # router's or a well-known one.
    CheckHostsAndDns         = $true
    # List the Windows optional features that are on but most PCs don't need.
    CheckWindowsFeatures     = $true
    # List folders of this many MB or more that uninstalled apps left behind (it knows
    # those apps from SaveAppLists). 0 = don't look.
    LeftoversMinMB           = 50
    # List the Chrome, Edge, Brave and Firefox extensions, and warn about new ones.
    CheckBrowserExtensions   = $true
    # Wired link speed, Wi-Fi signal and drops, and pings to the router and the internet.
    CheckNetwork             = $true
    # Temperatures, and whether the processor was slowed down by heat.
    CheckTemperatures        = $true
    # What woke the PC up, what can, and what keeps it from sleeping.
    CheckSleepWake           = $true
    # Warn about your certificates and your Windows password when they expire within this many days.
    # 0 = check neither.
    CertificateWarnDays      = 30
    # Warn when the graphics driver is older than this many days, with where to get a new one.
    # 0 = don't check.
    GraphicsDriverMaxAgeDays = 365
    # Warn when the BIOS is older than this many days, with where to look for a newer one.
    # 0 = don't check.
    BiosMaxAgeDays           = 730
    # Warn when a motherboard driver (chipset, network, sound) is older than this many days, with
    # the board maker's download page. 0 = don't check.
    BoardDriverMaxAgeDays    = 365
    # Warn when a Store app has waited this many days for the Store to update it (winget can't
    # update some Store apps; the "Store apps, second look" step checks them). 0 = never warn.
    StoreWaitWarnDays        = 7

    # ----- Time limits -----

    # A step is stopped if it runs longer than this many minutes, unless the step sets its own
    # limit (Windows Update and winget apps: 180, Disk cleanup: 90). Run "update.cmd -List" to see each limit.
    StepTimeoutMinutes       = 60
    # Your own limits for particular steps, e.g. @{ 'winget apps' = 90 }.
    StepTimeouts             = @{}
    # A step that fails with what looks like a network problem (no connection, a timeout, a server
    # that didn't answer) is tried once more after NetworkRetryDelaySeconds, unless it failed
    # the same way in its last 3 runs.
    RetryOnNetworkError      = $true
    NetworkRetryDelaySeconds = 60
    # Steps that don't get in each other's way run side by side, which makes a run much shorter: this
    # many at a time. What has to wait still does: nothing is installed before the restore point and the
    # driver backup are there, installers run one by one, and the cleanup comes last. 0 = automatic: half
    # of what the processor can do at once, 2 to 8. 1 = one after another. On battery, and in a scheduled
    # run while you use the PC, at most 2.
    StepsAtOnce              = 0

    # ----- Reports and alerts -----

    # Logs, reports, app lists and run history older than this many months are deleted. 0 = keep only
    # this month.
    LogRetentionMonths       = 6
    # Logs of months longer ago than this are zipped (<step>\<month>.zip): they take about a tenth
    # of the space. The menu's log window shows the months not zipped yet. 0 = never zip.
    CompressLogsAfterMonths  = 2

    # Save lists of installed apps before and after each run, to show what changed in the report. The
    # menu's "Go back to an older version" and "Install apps from a run's lists" work from them too.
    SaveAppLists             = $true

    # Show a Windows notification when the run finishes (click it to open the run's report).
    # $false also stops the weekly summary's, but not the one about a health score that dropped.
    Notifications            = $true

    # Write each run's result to the Windows Event Log (Application log, source "UpdateWindows";
    # 1000 = OK, 1001 = warnings, 1002 = a step failed, 1003 = cancelled).
    WriteEventLog            = $true

    # Push notifications to your phone. Put the URL in settings.local.psd1, not here:
    #   ntfy     https://ntfy.sh/<a long random topic name>   (then subscribe to it in the ntfy app)
    #   Discord  a channel webhook URL
    #   Slack    an incoming webhook URL
    #   Telegram https://api.telegram.org/bot<token>/sendMessage?chat_id=<your chat id>
    PushNotifyUrl            = ''
    # When to send one: 'problems' (a step failed or the run was cancelled), 'always' or 'never'.
    # Results of a scheduled run that ends in QuietHours are not sent. The weekly summary is sent
    # whatever this says.
    PushNotifyWhen           = 'problems'
    # A summary of the past week (runs, apps updated, free space, crashes, startup time) on the
    # first run on or after this day, as a Windows notification and a push notification (when
    # PushNotifyUrl is set). 'never' = no digest.
    WeeklyDigest             = 'Monday'
    # A notification (and a push notification, when PushNotifyUrl is set) when the health score
    # drops this many points or more since the last run, with what took the points. 0 = never.
    HealthDropAlert          = 10

    # ----- Suggestions -----

    # Look for newly installed tools that an extra step could update too (e.g. rustup, pipx, Scoop), and
    # mention new ones in the notification.
    SuggestNewSteps          = $true

    # Suggestions you don't want, by name (parts work too), e.g. @('Azure CLI', 'Conda').
    IgnoredSuggestions       = @()
}
