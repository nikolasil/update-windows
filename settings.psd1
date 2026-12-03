# Settings for update.ps1. Delete a line to use its default.
@{
    # Log folders (and run history) older than this many months are deleted.
    LogRetentionMonths       = 6

    # Temp files, Windows Update downloads and crash dumps older than this many days are deleted
    # by "Disk cleanup".
    TempFileAgeDays          = 7
    # Recycle Bin items deleted more than this many days ago are emptied by "Disk cleanup".
    # 0 = leave the Recycle Bin alone.
    RecycleBinAgeDays        = 30
    # Clear package manager download caches (pip, npm, Yarn, Chocolatey, NuGet) in "Disk cleanup".
    ClearPackageCaches       = $true

    # Most space System Restore may use on C:, in GB. Set to 0 to skip the restore point.
    RestorePointMaxGB        = 5

    # Checks before the run. The run is cancelled if C: has less free space than this, in GB.
    MinFreeSpaceGB           = 10
    # Laptops: cancel when not plugged in at all ($true), or only when the battery is below
    # MinBatteryPercent ($false).
    RequireACPower           = $false
    MinBatteryPercent        = 50
    # Run on a metered connection (phone hotspot, capped plan)? Updates can download several GB.
    AllowMeteredConnection   = $false
    # Cancel when a restart from earlier updates is still pending ($false = just warn).
    CancelIfRestartPending   = $false

    # A step is stopped if it runs longer than this many minutes, unless the step sets its own
    # limit (Windows Update: 180, Disk cleanup: 90). Run "update.cmd -List" to see each limit.
    StepTimeoutMinutes       = 60
    # Your own limits for particular steps, e.g. @{ 'winget apps' = 90 }.
    StepTimeouts             = @{}

    # Steps to never run. Parts of names work too, e.g. @('Docker', 'Disk cleanup').
    DisabledSteps            = @()

    # winget package IDs to leave on their current version, e.g. @('Microsoft.VisualStudio.2022.Community').
    # They are pinned only while the run upgrades; any pins of your own are left as they are.
    WingetExclude            = @()

    # Upgrade every outdated pip package (not just pip itself) for each Python.
    UpgradeAllPipPackages    = $true

    # Move Node.js to the newest LTS major version when it is on an older one.
    UpgradeNodeToLts         = $true

    # How often "System file check" (DISM + SFC, 10-30 minutes) runs, in days. 0 = never.
    SystemFileCheckEveryDays = 30

    # Show a Windows notification when the run finishes (click it to open the run's report).
    Notifications            = $true

    # Look for newly installed tools that could be updated too (e.g. rustup, pipx, Scoop),
    # draft a step for each in the suggested-steps folder, and mention new ones in the notification.
    SuggestNewSteps          = $true

    # Suggestions you don't want, by name (parts work too), e.g. @('Azure CLI', 'Conda').
    IgnoredSuggestions       = @()
}
