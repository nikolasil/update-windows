# Settings for update.ps1. Delete a line to use its default.
@{
    # Log folders older than this many months are deleted.
    LogRetentionMonths    = 6

    # Temp files older than this many days are deleted by "Disk cleanup".
    TempFileAgeDays       = 7

    # Most space System Restore may use on C:, in GB. Set to 0 to skip the restore point.
    RestorePointMaxGB     = 5

    # The run is cancelled if C: has less free space than this, in GB.
    MinFreeSpaceGB        = 10

    # A step is stopped if it runs longer than this many minutes, unless the step sets its own
    # limit (Windows Update: 180, Disk cleanup: 90). Run "update.cmd -List" to see each limit.
    StepTimeoutMinutes    = 60
    # Your own limits for particular steps, e.g. @{ 'winget apps' = 90 }.
    StepTimeouts          = @{}

    # Steps to never run. Parts of names work too, e.g. @('Docker', 'Disk cleanup').
    DisabledSteps         = @()

    # Upgrade every outdated pip package (not just pip itself) for each Python.
    UpgradeAllPipPackages = $true

    # Move Node.js to the newest LTS major version when it is on an older one.
    UpgradeNodeToLts      = $true

    # Show a Windows notification when the run finishes.
    Notifications         = $true

    # Look for newly installed tools that could be updated too (e.g. rustup, pipx, Scoop),
    # draft a step for each in the suggested-steps folder, and mention new ones in the notification.
    SuggestNewSteps       = $true

    # Suggestions you don't want, by name (parts work too), e.g. @('Azure CLI', 'Conda').
    IgnoredSuggestions    = @()
}
