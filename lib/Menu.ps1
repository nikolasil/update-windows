# The menu (menu.cmd, update.ps1 -Menu): the main window, with everything in one place. Its pages are
# at the left; Home says how the PC is (it's also the dashboard of the tray icon and of
# update.ps1 -Window Dashboard). It runs as administrator, so the runs it starts don't ask again; each
# opens as a page over the one it's on (Show-UiView in lib\Ui.ps1); a run has a window of its own.

# The menu's entries: Label, Help, and what to do - Args for update.ps1 (Wait: keep its window open at
# the end), or an Action name. The labels of switches say what a click will do.
# Where the window shows them: Page, and as a card there: Group (the heading above it), Icon, Title and
# at its right Button (that text; Accent: the page's main one), Switch, or else an arrow. The ones without
# an icon have places of their own (New-MenuForm). Yes: the button that says yes to its question.
# $CleanupTotal: how much space what the cleanup cleans takes up (Format-CleanupTotal).
function Get-MenuItems([bool]$Scheduled, [bool]$Desktop, [bool]$Tray, [string]$CleanupTotal = 'Measuring how much space they take up...', [bool]$Ready) {
    @(
        @{ Key = 'update'; Page = 'Update'; Icon = 0xE895; Title = 'Update everything'; Button = 'Update everything'; Accent = $true
           Label = 'Update everything'; Args = @()
           Help = 'Runs every step below: updates Windows and your apps, checks the PC and cleans up. Usually takes 5-30 minutes.' }
        @{ Key = 'check'; Page = 'Update'; Icon = 0xE721; Title = 'Check what would update'; Button = 'Check'
           Label = 'Check what would update'; Args = @('-Check')
           Help = 'Lists the updates that are waiting. Installs nothing.' }
        @{ Key = 'stop'; Page = 'Update'; Yes = 'Stop the run'
           Label = 'Stop the run'; Action = 'Stop'
           Help = 'While a run is going on: stops the step running now, and the rest are not run. The report says what was done.' }
        @{ Key = 'progress'; Page = 'Update'
           Label = 'Show the run'; Action = 'Progress'
           Help = 'While a run is going on: opens its window, with each step and what it says.' }
        @{ Key = 'only'; Page = 'Update'
           Label = 'Run only the ticked steps'; Action = 'Only'
           Help = 'Runs the steps ticked on the Update page, and nothing else.' }
        @{ Key = 'skip'; Page = 'Update'
           Label = 'Run all but the ticked steps'; Action = 'Skip'
           Help = 'Runs every step except the ones ticked on the Update page.' }
        @{ Key = 'list'; Page = 'Update'
           Label = 'Show the steps'; Action = 'List'
           Help = "Lists every step, whether it would run on this PC, and its time limit; and tools found that aren't updated yet." }
        @{ Key = 'extra'; Page = 'Update'; Group = 'Update more'; Icon = 0xE710; Title = 'Extra steps'
           Label = 'Switch on extra steps'; Action = 'ExtraSteps'
           Help = 'Developer tools, Office, and Dell, Lenovo or HP drivers: what runs can update too, if this PC has it. Each has a switch.' }
        @{ Key = 'unmanaged'; Page = 'Update'; Group = 'Update more'; Icon = 0xE774; Title = 'Programs to update yourself'
           Label = 'Show the programs to update yourself'; Action = 'Unmanaged'
           Help = "Programs on this PC that runs can't update, with a link to the maker's page when there is one." }
        @{ Key = 'ownsteps'; Page = 'Update'; Group = 'Update more'; Icon = 0xE70F; Title = 'Steps of your own'; Button = 'Open the folder'
           Label = 'Add steps of your own'; Action = 'OwnSteps'
           Help = 'For people who write PowerShell: files in this folder run with every full run, and updates of this tool leave them alone.' }

        @{ Key = 'cleanup'; Page = 'Clean up'; Icon = 0xEA99; Title = 'Clean up now'; Button = 'Clean up now...'; Accent = $true; Yes = 'Clean up'
           Label = 'Clean up now'; Args = @('-Only', 'Disk cleanup')
           Help = "Deletes files that Windows and apps no longer need, for good. The settings, under Cleanup, say which and how old. $CleanupTotal" }
        @{ Key = 'unused'; Page = 'Clean up'; Group = "Find things you don't need"; Icon = 0xE71D; Title = 'Unused apps'
           Label = 'Show the unused apps'; Action = 'UnusedApps'
           Help = "Apps you haven't opened in a while and the space they take (as of the last run). Tick some to uninstall them, or to leave them out of the list." }
        @{ Key = 'duplicates'; Page = 'Clean up'; Group = "Find things you don't need"; Icon = 0xE8C8; Title = 'Duplicate files'
           Label = 'Remove duplicate files'; Action = 'Duplicates'
           Help = 'Big files stored more than once, as the last search found them. Tick the copies to send to the Recycle Bin.' }
        @{ Key = 'biggest'; Page = 'Clean up'; Group = "Find things you don't need"; Icon = 0xEDA2; Title = 'Biggest files'
           Label = 'Show the biggest files'; Action = 'Biggest'
           Help = "A drive's 200 biggest files, with a button to show one in File Explorer." }
        @{ Key = 'olddrivers'; Page = 'Clean up'; Group = "Find things you don't need"; Icon = 0xE772; Title = 'Old driver versions'
           Label = 'Remove old driver versions'; Action = 'OldDrivers'
           Help = "Drivers make devices work. Windows keeps the old ones after installing newer ones, a gigabyte or more for graphics. Tick the ones to remove." }
        @{ Key = 'startup'; Page = 'Clean up'; Group = 'Make the PC start faster'; Icon = 0xE7E8; Title = 'What starts with Windows'
           Label = 'Choose what starts with Windows'; Action = 'Startup'
           Help = 'Everything that starts by itself when you sign in, each with a switch. Fewer of them make the PC start faster.' }
        @{ Key = 'cleanups'; Page = 'Clean up'; Group = 'Afterwards'; Icon = 0xE8FD; Title = 'What cleanup removed'
           Label = 'Show what cleanup removed'; Action = 'CleanupRecords'
           Help = 'Opens a list in Notepad: each file, Recycle Bin item and cache the last cleanup removed, with its size.' }

        @{ Key = 'dashboard'; Page = 'Home'; Title = 'Home'
           Label = 'Show the dashboard'; Action = 'Dashboard'
           Help = "The PC at a glance: its health score (security, drives, crashes, backups, space), the free space, the last run and the checks that need a look, with buttons for what you do most." }
        @{ Key = 'report'; Page = 'Reports'; Icon = 0xE9F9; Title = 'The last report'
           Label = 'Open the last report'; Action = 'Report'
           Help = "The last run's results, what changed, warnings, and how long each step took." }
        @{ Key = 'history'; Page = 'Reports'; Icon = 0xE81C; Title = 'History'
           Label = 'Open the history'; Action = 'History'
           Help = 'Every run in one table, with charts of free space, crashes, startup time and drive health.' }
        @{ Key = 'month'; Page = 'Reports'; Icon = 0xE787; Title = 'This month'
           Label = "Open the month's summary"; Action = 'Month'
           Help = "The month's runs, steps that warned or failed, the apps updated, added or removed, free space, crashes and drive wear. Earlier months are in the history." }
        @{ Key = 'reports'; Page = 'Reports'; Icon = 0xE8FD; Title = 'All reports'
           Label = 'Show all reports'; Action = 'AllReports'
           Help = 'Every page the runs wrote, to open any of them: the report of each run, the months, the history and the last comparison.' }
        @{ Key = 'compare'; Page = 'Reports'; Group = 'Look closer'; Icon = 0xE9D5; Title = 'Compare two runs'
           Label = 'Compare two runs'; Action = 'Compare'
           Help = 'Pick two runs to see side by side how each step went, what was measured, and which apps differ.' }
        @{ Key = 'logs'; Page = 'Reports'; Group = 'Look closer'; Icon = 0xE8A5; Title = 'Step logs'
           Label = "Open a step's log"; Action = 'Logs'
           Help = "Everything each step wrote while it ran, day by day: where to look for why something failed." }
        @{ Key = 'support'; Page = 'Reports'; Group = 'Get help'; Icon = 0xE897; Title = 'Support bundle'; Button = 'Make a bundle'
           Label = 'Make a support bundle'; Action = 'Support'
           Help = "Makes one file to send to someone who helps you, and shows it in File Explorer: the last run's report, the logs of what went wrong and this PC's details. Private settings are left out." }
        @{ Key = 'clear'; Page = 'Reports'; Group = 'Clear'; Icon = 0xE74D; Title = 'Clear all runs and history'; Button = 'Clear...'; Yes = 'Move to the Recycle Bin'
           Label = 'Clear all runs and history'; Action = 'ClearHistory'
           Help = "Moves every run's report and logs, the history and its charts to the Recycle Bin (asks first). The driver backups are kept." }

        @{ Key = 'undo'; Page = 'Fix and go back'; Icon = 0xE7A7; Title = 'Go back to an older version'
           Label = 'Go back to an older version'; Action = 'Undo'
           Help = "When an updated app gives trouble: puts back the version it had before a run, and keeps it there if you like. Not for Windows updates or Store apps." }
        @{ Key = 'restore'; Page = 'Fix and go back'; Icon = 0xE777; Title = 'Restore points'
           Label = 'Show the restore points'; Action = 'RestorePoints'
           Help = 'Take Windows itself back to an earlier day; your own files stay as they are. Runs make a point first, at most one a day.' }
        @{ Key = 'reinstall'; Page = 'Fix and go back'; Icon = 0xE896; Title = "Install apps from a run's lists"
           Label = "Install apps from a run's lists"; Action = 'Reinstall'
           Help = "Each run saves a list of your apps. Pick a run and install what was there: for a new PC, or to get back what went missing." }
        @{ Key = 'gaming'; Page = 'Fix and go back'; Group = 'Repair'; Icon = 0xE7FC; Title = 'Gaming Services'; Button = 'Repair...'; Yes = 'Reinstall'
           Label = 'Repair Gaming Services'; Action = 'RepairGaming'
           Help = 'Reinstalls the part of Windows that runs Xbox app and Game Pass games: the usual fix when those won''t install or start. Asks first.' }

        @{ Key = 'schedule'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE787; Title = 'Scheduled runs'; Switch = $true } + $(
            if ($Scheduled) { @{ Label = 'Turn the scheduled runs off'; Action = 'Unschedule'
                                 Help = 'Stop updating by itself (the settings keep the schedule for later).' } }
            else { @{ Label = 'Turn the scheduled runs on'; Action = 'Schedule'
                      Help = 'Update by itself on the days and time in the settings (Schedule).' } })
        @{ Key = 'desktop'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE8FC; Title = 'Desktop shortcut'; Switch = $true } + $(
            if ($Desktop) { @{ Label = 'Remove the desktop shortcut'; Action = 'NoDesktop'; Help = "Takes 'Update Windows' off the desktop." } }
            else { @{ Label = 'Add a desktop shortcut'; Action = 'Desktop'; Help = "Puts 'Update Windows' on the desktop; it opens this window." } })
        @{ Key = 'tray'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xEA8F; Title = 'Tray icon at sign-in'; Switch = $true } + $(
            if ($Tray) { @{ Label = 'Stop the tray icon at sign-in'; Action = 'NoTray'
                            Help = "The tray icon no longer starts when you sign in (close the running one with ""Close the tray icon"" in its panel)." } }
            else { @{ Label = 'Show the tray icon'; Action = 'Tray'
                      Help = 'A mark by the clock that shows how the last run went, now and whenever you sign in. Click it for a small panel.' } })
        @{ Key = 'ready'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE945; Title = 'Open at once'; Switch = $true } + $(
            if ($Ready) { @{ Label = 'Stop keeping this window ready'; Action = 'NoReady'
                             Help = "This window is loaded and Windows asks for permission each time it's opened, as before." } }
            else { @{ Label = 'Keep this window ready'; Action = 'Ready'
                      Help = "Keeps this window loaded in the background, from when you sign in, so it opens without waiting and without Windows' question. Takes about 200 MB of memory." } })
        @{ Key = 'newversion'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE896; Title = 'Check for a new version'; Button = 'Check'; Yes = 'Install'
           Label = 'Check for a new version'; Action = 'NewVersion'
           Help = "Looks for a newer Update Windows, and asks before installing it. This is version $(Get-AppVersion). Full runs look for one too." }
        @{ Key = 'whatsnew'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE781; Title = "What's new"
           Label = "What's new"; Action = 'WhatsNew'
           Help = 'What changed in each version. Opens the page on GitHub in your browser.' }
        @{ Key = 'doctor'; Page = 'This tool'; Group = 'Update Windows'; Icon = 0xE95E; Title = 'Check this setup'; Button = 'Check'
           Label = 'Check this setup'; Action = 'Doctor'
           Help = "When runs don't work: looks at the internet, the schedule, the settings, the free space and more, and says what to do. Changes nothing." }
        @{ Key = 'uninstall'; Page = 'This tool'; Group = 'Remove'; Icon = 0xE74D; Title = 'Remove Update Windows from this PC'; Button = 'Remove...'; Yes = 'Remove'
           Label = 'Remove Update Windows from this PC'; Action = 'Uninstall'
           Help = 'Lists what this tool set up (the schedule, shortcuts, tray icon and such), and asks before removing it. Your settings and reports go only if you want.' }
        @{ Key = 'settings'; Page = 'Settings'
           Label = 'Settings'; Args = @('-Settings')
           Help = 'Change the settings: schedule, restarting, checks, what gets updated, alerts.' }
    )
}

# One line about the last run, from update-logs\history.csv.
function Get-LastRunText($History) {
    $steps = @(Get-LastRunRows $History)
    if (-not $steps.Count) { return 'Last run: none yet.' }
    $last = $steps[0].Run
    $failed = @($steps | Where-Object { $_.Status -like 'FAILED*' })
    $warned = @($steps | Where-Object { $_.Status -like '*warnings*' })
    $result = if ($failed.Count) { "$($failed.Count) step(s) failed: $(($failed.Step) -join ', ')" }
              elseif ($warned.Count) { "OK, with warnings in $(($warned.Step) -join ', ')" }
              else { "all $($steps.Count) steps OK" }
    "Last run: $last - $result."
}

# The newest run report, or $null.
function Get-LastReportPath([string]$LogRoot) {
    $dir = Join-Path $LogRoot 'Report'
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.html' -File | Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
}

# What the cleanup deletes with these settings, to ask before it does.
function Get-CleanupQuestion([hashtable]$Settings) {
    $what = @("temporary files, update downloads and crash reports older than $($Settings.TempFileAgeDays) days")
    if ($Settings.RecycleBinAgeDays -gt 0) { $what += "what has been in the Recycle Bin for more than $($Settings.RecycleBinAgeDays) days" }
    if ($Settings.ClearPackageCaches) { $what += 'installers that developer tools downloaded' }
    $what += 'old copies of Windows'' own files'
    "Clean up now?`n`nThis deletes for good:`n$(($what | ForEach-Object { "- $_" }) -join "`n")`n`nYour documents, pictures and apps are not touched. The settings, under Cleanup, say what to delete."
}

# The settings as they are saved now: another window of this program may have saved some. While the file can't be
# read, the ones from before stay.
function Update-RunSettings([string]$Root) {
    $now = Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root)
    if (-not $SettingsUnreadable) { $Run.Settings = $now }
}

# Does what a menu entry says. $Steps: the steps ticked for "Update only the ticked steps".
# $AskYesNo: asks a yes/no question (the window shows a message box), true for yes; without it,
# nothing that asks first is done. $Pick: a run and an app in it (Run, Name), for going back to an older version.
# Returns a message to show, or $null.
function Invoke-MenuItem([hashtable]$Item, [string]$Root, [string[]]$Steps, [scriptblock]$AskYesNo = { $false }, [switch]$InWindow, [hashtable]$Pick) {
    $script = Join-Path $Root 'update.ps1'
    Update-RunSettings $Root
    $command = { param([string]$Option) "& '$($script -replace "'", "''")' $Option" }
    # Installed: Windows' own way, which also removes the program.
    if ($Item.Key -eq 'uninstall' -and (Test-Installed $Root)) { Start-Process (Join-Path $Root 'unins000.exe'); return $null }
    # A run, in a window of its own, or the settings.
    if ($Item.Key -eq 'settings') { if ($InWindow) { Show-SettingsWindow $Root } else { Start-App $Root $Item.Args }; return $null }
    if ($Item.Key -eq 'cleanup' -and -not (& $AskYesNo (Get-CleanupQuestion (Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root))))) { return $null }
    if ($Item.ContainsKey('Args')) { Start-App $Root (@('-Window', 'Run') + $Item.Args); return $null }
    switch ($Item.Action) {
        'Only' {
            $picked = @($Steps | Where-Object { "$_".Trim() })
            if (-not $picked.Count) { return 'Tick the steps to run first. They are on the Update page, under Choose steps.' }
            Start-App $Root @('-Window', 'Run', '-Only', (($picked -replace ',', '?') -join ','))   # a comma in a name isn't one between names
        }
        'Skip' {
            $picked = @($Steps | Where-Object { "$_".Trim() })
            if (-not $picked.Count) { return 'Tick the steps to leave out first. They are on the Update page, under Choose steps.' }
            Start-App $Root @('-Window', 'Run', '-Skip', (($picked -replace ',', '?') -join ','))
        }
        'Progress' {
            if (-not (Test-RunInProgress)) { return 'No run is going on.' }
            Start-App $Root @('-Window', 'Progress')
        }
        'List' { [void](Show-CommandWindow -OnlyLooks 'The steps' (& $command '-List') 'Looking at which steps would run on this PC. This takes a few seconds.' 'Every step, and whether it would run on this PC.') }
        'Doctor' { [void](Show-CommandWindow -OnlyLooks 'Check this setup' (& $command '-Doctor') 'Looking at what runs depend on. This takes a few seconds.' 'What runs depend on. Lines with LOOK or FIX say what to do.') }
        'NewVersion' {
            $now = Get-AppVersion $Root
            Set-UiWait $true
            try { $release = Get-LatestRelease } catch { return "Couldn't reach GitHub to look for a new version. Check the internet connection and try again." }
            finally { Set-UiWait $false }
            if (-not (Test-NewerVersion $release.Version $now)) { return "You have the newest version ($now)." }
            $out = "Version $($release.Version) is out; you have $now."
            if (-not (Test-Installed $Root)) { return "$out This copy wasn't made by the installer: get the new version with git pull, in $Root" }
            if (-not $release.Url) { return "$out Its installer can't be downloaded yet: try again in a few minutes." }
            if (Test-RunInProgress) { return "$out A run is going on: try again once it has finished." }
            $news = if ($release.News.Count) { "`n`nWhat's new:`n$(($release.News | ForEach-Object { "- $_" }) -join "`n")" }
            if (-not (& $AskYesNo "$out$news`n`nInstall it now? This window closes, and opens again by itself in about a minute. Your settings and reports stay.")) { return $null }
            Set-UiWait $true
            try { [void](Save-Release $release $Root) } catch { return "Version $($release.Version) was not installed: $_" }
            finally { Set-UiWait $false }
            Install-WaitingUpdate $Root -Open
            $script:MenuCloses = $true
        }
        'WhatsNew' { Open-AsUser $ReleasePage; Set-VersionSeen $Root }
        'Schedule' { if (Test-OtherAccount) { return Get-OtherAccountText }; Register-UpdateTask $script $Run.Settings }
        'Unschedule' {
            $owner = Get-OtherTaskOwner
            if ($owner -and -not (& $AskYesNo "Switch the scheduled runs off?`n`n$owner set them up, for the whole PC. After this, nobody's do that any more.")) { return $null }
            [void](Unregister-UpdateTask)
        }
        'Uninstall' {
            if (Test-RunInProgress) { return 'A run is going on. Remove it once the run has finished.' }
            $items = @(Get-UninstallItems $Root)
            $list = if ($items.Count) { "This removes what Update Windows set up on this PC:`n`n$(($items | ForEach-Object { "- $($_.Label)" }) -join "`n")" } else { 'Update Windows has nothing set up outside its folder.' }
            if ($items.Count -and -not (& $AskYesNo "$list`n`nIts folder, your settings and the reports stay.")) { return $null }
            $left = @(foreach ($i in $items) { $problem = Remove-UninstallItem $i; if ($problem) { "- $($i.Label): $problem" } })
            $rest = "To finish, delete its folder: $Root`nThe settings and reports are in there too."
            if ($left.Count) { return "Removed, except:`n`n$($left -join "`n")`n`n$rest" }
            return $(if ($items.Count) { "Removed. $rest" } else { "$list $rest" })
        }
        'Stop' {
            if (-not (Test-RunInProgress)) { return 'No run is going on.' }
            $p = Get-RunProgress $Run.LogRoot
            $now = if ($p) { "It's on $(Format-RunProgress $p). " }
            if (-not (& $AskYesNo "Stop the run?`n`n${now}That step is stopped where it is, so what it was installing may be half done, and the steps after it are not run. What is already updated stays. Run it again later for the rest.")) { return $null }
            Request-RunStop $Run.LogRoot
            return "Stopping the run. Its window says when it's done; the report lists what was stopped."
        }
        'Report' {
            $report = Get-LastReportPath $Run.LogRoot
            if ($report) { Open-Report $report } else { return 'No reports yet: each run writes one when it finishes. Update everything makes the first.' }
        }
        'History' {
            $page = Join-Path $Run.LogRoot 'History.html'
            if (Test-Path -LiteralPath $page) { Open-Report $page } else { return 'No runs recorded yet: the history starts with the first run that finishes.' }
        }
        'Month' {
            # This month's, or the newest there is.
            $page = Get-ChildItem -Path (Join-Path $Run.LogRoot 'Monthly') -Filter '????-??.html' -File -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
            if ($page) { Open-Report $page.FullName } else { return 'No monthly summary yet: a run writes it.' }
        }
        'AllReports' { return Show-AllReports }
        'RestorePoints' { Show-RestorePoints }
        'UnusedApps' { return Show-UnusedApps $Root }
        'Undo' { return Show-UndoWindow $Root $Pick.Run $Pick.Name }
        'Compare' { return Show-CompareRuns }
        'OldDrivers' { return Show-OldDrivers }
        'Biggest' { return Show-BiggestFiles }
        'Duplicates' { return Show-DuplicateFiles }
        'RepairGaming' {
            if (-not @(Get-AppxPackage -AllUsers Microsoft.GamingServices -ErrorAction SilentlyContinue).Count) {
                if (-not (& $AskYesNo "Install Gaming Services?`n`nIt isn't installed. The Xbox app's games need it; it comes from the Microsoft Store.")) { return $null }
                [void](Show-CommandWindow 'Installing Gaming Services' (Get-GamingServicesRepairCommand -Install) 'Installing it from the Microsoft Store.' 'Gaming Services is installed. Restart the PC now.')
                return $null
            }
            if (-not (& $AskYesNo "Reinstall Gaming Services?`n`nIt's removed and installed again from the Microsoft Store. Xbox app games stay installed; close them first.")) { return $null }
            [void](New-SafetyRestorePoint 'repairing Gaming Services')
            $well = Show-CommandWindow 'Repairing Gaming Services' (Get-GamingServicesRepairCommand) 'Removing it and installing it again from the Microsoft Store.' 'Gaming Services is installed again. Restart the PC now.'
            if ($script:CommandGoesOn) { return 'The repair goes on by itself. Give it a few minutes, then restart the PC.' }
            if (-not $well) { return "That didn't finish. If Gaming Services is gone now, press Repair again to install it." }
        }
        'Logs' { return Show-LogWindow }
        'Dashboard' { return Show-Dashboard $Root }
        'CleanupRecords' {
            $records = @(Get-CleanupRecords $Run.LogRoot)
            if (-not $records.Count) { return 'No cleanup has been recorded yet. The Disk cleanup step keeps a list of what it removes.' }
            Start-Process notepad.exe -ArgumentList "`"$($records[0].Path)`""
        }
        'Support' {
            $zip = Export-SupportBundle $Run.LogRoot $Run.Settings
            if (-not $zip) { return 'There are no runs yet: a support bundle holds the last run''s logs.' }
            Start-Process explorer.exe -ArgumentList "/select,`"$zip`""
        }
        'Startup' { return Show-StartupApps }
        'ExtraSteps' { return Show-ExtraSteps $Root }
        'Unmanaged' { return Show-UnmanagedPrograms }
        'OwnSteps' { Open-AsUser (New-OwnStepsFolder $Root) }
        'Reinstall' { return Show-ReinstallWindow }
        'ClearHistory' {
            if (Test-RunInProgress) { return 'A run is going on. Clear the runs once it has finished.' }
            $items = @(Get-RunDataItems $Run.LogRoot)
            if (-not $items.Count) { return 'There are no runs to clear.' }
            $question = "Move every run's report and logs, the history and its charts ($(Format-Size (Get-RunDataSize $items))) to the Recycle Bin?`n`n" +
                        'You can restore them from there until it is emptied. The driver backups are kept, and so is what the checks compare with next time.'
            if (-not (& $AskYesNo $question)) { return $null }
            $failed = Clear-RunData $items
            Save-FirstStartMark $Root   # not as on a new PC
            if ($failed) { return "Moved to the Recycle Bin, except $failed item(s) in use." }
            return 'All runs and the history are in the Recycle Bin; restore them from there if you need them.'
        }
        'Desktop' { if (Test-OtherAccount) { return Get-OtherAccountText }; Set-Shortcut 'Desktop' $Root }
        'NoDesktop' { Set-Shortcut 'Desktop' $Root -Remove }
        'Tray' { if (Test-OtherAccount) { return Get-OtherAccountText }; Set-Shortcut 'Tray' $Root }
        'NoTray' { Set-Shortcut 'Tray' $Root -Remove }
        'Ready' { if (Test-OtherAccount) { return Get-OtherAccountText }; Register-StandbyTask $Root }
        'NoReady' { Unregister-StandbyTask $Root }
    }
    $null
}

# ----- The window -----

# The window's pages, in order: Name, Icon, Lead (a line under the title). Home has no title of its
# own: it says how the PC is.
function Get-MenuPages {
    @(
        @{ Name = 'Home'; Icon = 0xE80F }
        @{ Name = 'Update'; Icon = 0xE895
           Lead = "A run opens a window that shows each step. You can close that window and use the PC meanwhile, but an app may close while it's updated. The PC isn't restarted unless the settings say so." }
        @{ Name = 'Clean up'; Icon = 0xEA99; Lead = 'Free some space on this PC, and choose what starts with it.' }
        @{ Name = 'Reports'; Icon = 0xE9F9; Lead = 'What the runs did, and what they found. The first three open in your browser.' }
        @{ Name = 'Fix and go back'; Icon = 0xE90F; Lead = 'When something stopped working, or an update did harm.' }
        @{ Name = 'This tool'; Icon = 0xE7F8; Lead = "When it runs and where it shows. This is version $(Get-AppVersion)." }
    )
}

# What each step does, in a few words, for someone who doesn't know its name (the Update page). The pip
# steps, one per Python, are under 'pip'. A step of your own gets its file's name.
$StepHelp = @{
    'Self-update'                   = 'Looks for a newer version of this tool'
    'Restore point'                 = 'A point Windows can go back to if an update does harm'
    'PowerShell modules'            = "Add-ons for PowerShell, Windows' command line"
    'Driver backup'                 = 'Copies the drivers first, in case a new one is bad'
    'Windows Update'                = "Windows' own updates, and the drivers it offers"
    'Defender definitions'          = "The list of viruses Windows' antivirus knows"
    'winget apps'                   = "Your installed apps, with winget, Microsoft's app installer"
    'Microsoft Store apps'          = 'Apps from the Microsoft Store'
    'Chocolatey packages'           = 'Apps installed with Chocolatey'
    'WSL'                           = 'The part of Windows that runs Linux'
    'Node.js'                       = 'Moves it to the version with long-term support'
    'npm global packages'           = 'Command-line tools installed with npm'
    'VS Code extensions'            = 'Add-ons of the Visual Studio Code editor'
    'pip'                           = 'The packages of this Python'
    '.NET tools'                    = 'Command-line tools installed with .NET'
    'GitHub CLI extensions'         = "Add-ons of GitHub's command-line tool"
    'Docker cleanup'                = 'Deletes leftover Docker images and build files'
    'Flutter'                       = 'The kit for building Flutter apps'
    'Security status'               = 'Whether antivirus, firewall and the like are on'
    'Certificates and passwords'    = 'Whether one of yours expires soon'
    'Defender scan'                 = 'A quick virus scan (not at every run)'
    'Disk and battery health'       = 'Wear and errors, before something breaks'
    'Temperatures'                  = 'Whether the PC gets too hot'
    'Graphics driver and BIOS'      = 'Whether they are old, and where to get newer ones'
    'Old driver versions'           = 'Lists them, or removes them if the settings say so'
    'System file check'             = "Repairs Windows' own files (not at every run)"
    'Windows status'                = 'Crashes, the last restart, activation'
    'Optional updates'              = 'Updates Windows only installs when you ask'
    'Sleep and wake'                = 'What wakes the PC, or keeps it awake'
    'Network'                       = 'Speed, Wi-Fi signal and lost connections'
    'Startup apps'                  = 'What is new among what starts with Windows'
    'Scheduled tasks and services'  = 'What is new among what runs in the background'
    'Hosts file and DNS'            = 'Whether something redirects your web traffic'
    'Backups'                       = 'Whether your files are backed up'
    'Windows features'              = 'Parts that are on but most PCs never need'
    'Disk space report'             = 'Which folders grew'
    'Downloads folder'              = 'Installers and big old files that could go'
    'Unused apps'                   = "Apps you haven't opened in a long time"
    'Leftovers of uninstalled apps' = 'Folders that apps left behind'
    'Duplicate files'               = 'Big files stored twice (not at every run)'
    'Browsers'                      = 'Whether they are current; can update Chrome and Edge'
    'Browser extensions'            = 'New add-ons in your browsers'
    'Store apps, second look'       = 'Asks the Store again for apps still waiting'
    'Disk cleanup'                  = 'Deletes old temp files, caches and old Recycle Bin items for good'
}
function Get-StepHelp([string]$Name, [string]$File, [string]$Own) {
    if ($StepHelp[$Name]) { $StepHelp[$Name] } elseif ($Name -like 'pip (*') { $StepHelp['pip'] } elseif ($Own) { "A step of your own ($Own)" }
    elseif ($File -eq '700-extra') { 'An extra step you switched on' } elseif ($File) { "A step of your own (steps\$File)" } else { '' }
}

# The steps in groups, by the number their file's name starts with: 800-899 are checks, later ones
# cleanup, and the rest updates. Returns @{ Name; Steps }.
function Get-StepGroups($Definitions) {
    $groups = [ordered]@{ Updates = @(); Checks = @(); Cleanup = @() }
    foreach ($d in $Definitions) {
        $n = if ("$($d.File)" -match '^(\d+)') { [int]$Matches[1] } else { 0 }
        $groups[$(if ($n -lt 800) { 'Updates' } elseif ($n -lt 900) { 'Checks' } else { 'Cleanup' })] += $d.Name
    }
    $about = @{ Updates = 'Bring things up to date, after making it possible to go back.'; Checks = 'Look for problems and tell you. The few that can change something say so.'; Cleanup = 'Frees space, last.' }
    @(foreach ($g in $groups.Keys) { if ($groups[$g].Count) { @{ Name = $g; Steps = $groups[$g]; About = $about[$g] } } })
}

# A moment in words: 'today at 17:27', 'on Sunday at 03:00' (within a week), 'on 28 December at 17:27'.
function Format-When([datetime]$When, [datetime]$Now = (Get-Date)) {
    $en = [Globalization.CultureInfo]::InvariantCulture
    $days = ($When.Date - $Now.Date).Days
    $day = if ($days -eq 0) { 'today' } elseif ($days -eq -1) { 'yesterday' } elseif ($days -eq 1) { 'tomorrow' }
           elseif ([math]::Abs($days) -lt 7) { "on $($When.ToString('dddd', $en))" }
           elseif ($When.Year -eq $Now.Year) { "on $($When.ToString('d MMMM', $en))" } else { "on $($When.ToString('d MMMM yyyy', $en))" }
    "$day at $($When.ToString('HH:mm', $en))"
}

# When a run was, in words; what can't be read as a time stays as it is.
function Format-RunWhen([string]$Text) {
    $time = ConvertTo-RunTime $Text
    if ($time) { Format-When $time } else { $Text }
}

# Whether the last run is more than 30 days ago.
function Test-LongSinceRun([string]$LastRun) {
    $time = ConvertTo-RunTime $LastRun
    [bool]($time -and $time -lt (Get-Date).AddDays(-30))
}

# The window: @{ Window; Page (the one shown); Pages (name -> panel); Nav (name -> button); Buttons (key
# -> what to click: every entry has one); Helps and Facts (key -> texts on its card); Steps (name -> check
# box); StepTips; Search; Headline, LastRun, Status, ...; Runners (what can't be clicked during a run) }.
# Update-MenuForm fills in the status and the switches.
# So that it opens quickly, only Home is made at once. What the other pages have is in ToMake, and is made one
# part at a time once the window is drawn, or when a page is needed before that (Initialize-MenuPage). Until then
# Buttons, Helps, Facts, Steps, Runners and RunCards don't have what's on that page.
function New-MenuForm([string]$Root, [switch]$Dark = (Test-DarkMode)) {
    $theme = @{}; if ($PSBoundParameters.ContainsKey('Dark')) { $theme.Dark = $Dark }
    $ui = New-UiWindow -Title 'Update Windows' -Width 1116 -Height 720 -MinWidth 860 -MinHeight 560 @theme -Xaml @'
<Grid>
  <Grid.ColumnDefinitions><ColumnDefinition x:Name="NavColumn" Width="248"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
  <DockPanel x:Name="NavPanel" Margin="8,8,8,4" LastChildFill="False">
    <Grid x:Name="SearchPlace" DockPanel.Dock="Top" Margin="4,0,4,12">
      <Grid x:Name="SearchBox"><TextBox x:Name="Search" Tag="Find a task" Padding="8,0,28,0" AutomationProperties.Name="Find a task"/>
        <TextBlock Style="{StaticResource Icon}" Text="&#xE721;" FontSize="12" Foreground="{DynamicResource Text2}" HorizontalAlignment="Right" Margin="0,0,11,0" IsHitTestVisible="False"/></Grid>
    </Grid>
    <StackPanel x:Name="NavTop" DockPanel.Dock="Top"/>
    <StackPanel x:Name="NavBottom" DockPanel.Dock="Bottom"/>
  </DockPanel>
  <Grid Grid.Column="1">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid x:Name="SearchTop" Margin="24,8,32,4"/>
    <ScrollViewer x:Name="Scroll" Grid.Row="1" Style="{StaticResource PageScroll}">
      <Grid Margin="24,8,32,24"><Grid.ColumnDefinitions><ColumnDefinition Width="*" MaxWidth="1000"/></Grid.ColumnDefinitions><Grid x:Name="PageHost"/></Grid>
    </ScrollViewer>
    <DockPanel x:Name="ViewPlace" Grid.Row="1" Grid.RowSpan="2" Visibility="Collapsed">
      <Button x:Name="ViewBack" DockPanel.Dock="Top" Style="{StaticResource BackButton}" HorizontalAlignment="Left" Margin="16,8,24,0"><StackPanel Orientation="Horizontal">
        <TextBlock Style="{StaticResource Icon}" Text="&#xE72B;" FontSize="12" Margin="0,0,10,0"/><TextBlock x:Name="ViewBackText"/></StackPanel></Button>
      <Grid x:Name="ViewArea"/>
    </DockPanel>
    <StackPanel x:Name="Wait" Grid.Row="1" Grid.RowSpan="2" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
    <Border x:Name="Bar" Grid.Row="2" Style="{StaticResource BarBorder}" Visibility="Collapsed"><DockPanel Margin="24,0,32,0">
      <StackPanel x:Name="BarButtons" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center"/>
      <TextBlock x:Name="Ticked" VerticalAlignment="Center" AutomationProperties.LiveSetting="Polite"/>
      <Button x:Name="ClearTicks" Style="{StaticResource LinkButton}" Content="Clear" Margin="16,0,0,0" HorizontalAlignment="Left"/>
    </DockPanel></Border>
  </Grid>
</Grid>
'@
    foreach ($n in 'NavColumn', 'NavPanel', 'SearchPlace', 'SearchBox', 'Search', 'SearchTop', 'NavTop', 'NavBottom', 'Scroll', 'PageHost', 'Bar', 'BarButtons', 'Ticked', 'ClearTicks', 'ViewPlace', 'ViewArea', 'ViewBack', 'ViewBackText', 'Wait') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.Root = $Root; $ui.Page = 'Home'; $ui.Compact = $null
    $ui.Pages = @{}; $ui.Nav = @{}; $ui.NavWords = @(); $ui.Buttons = @{}; $ui.Helps = @{}; $ui.Facts = @{}; $ui.Steps = [ordered]@{}
    $ui.Runners = @(); $ui.RunCards = @(); $ui.StepTips = @{}; $ui.Pending = @{}; $ui.Cache = @{}; $ui.HomeShown = $null; $ui.AllProblems = $false
    $ui.Cleanup = @{ Job = $null; Total = $null; Free = $null; Due = $true }   # see Update-MenuCleanup
    $ui.ToMake = New-Object 'Collections.Generic.List[object]'   # @{ Page; Do (a function's name); With }: see Initialize-MenuPage

    # Left: the pages, and at the bottom this tool's own things.
    foreach ($p in Get-MenuPages) {
        $b = New-Object Windows.Controls.RadioButton
        $b.Style = Get-UiStyle 'NavItem'
        $b.GroupName = 'Pages'; $b.Tag = $p.Name
        Set-MenuNavContent $ui $b $p.Icon $p.Name
        $ui.Nav[$p.Name] = $b
        [void]$(if ($p.Name -eq 'This tool') { $ui.NavBottom } else { $ui.NavTop }).Children.Add($b)
        $page = New-Object Windows.Controls.StackPanel
        $page.Visibility = 'Collapsed'
        if ($p.Name -ne 'Home') { $ui.ToMake.Add(@{ Page = $p.Name; Do = 'Add-MenuCards'; With = $p }) }
        if ($p.Name -eq 'Update') { $ui.ToMake.Add(@{ Page = $p.Name; Do = 'Add-MenuSteps' }) }
        $ui.Pages[$p.Name] = $page
        [void]$ui.PageHost.Children.Add($page)
    }
    # (Not marked although it was clicked: the settings stay open, see below.)
    Add-UiHandler $ui.Nav.Values 'Click' { param($Source) $ui = Get-UiRoot $Source; if ($ui.View -and -not $Source.IsChecked) { return }; $ui.Search.Text = ''; Set-MenuPage $ui $Source.Tag } 'Menu'
    # Screen readers and voice control pick it without a click.
    Add-UiHandler $ui.Nav.Values 'Checked' { param($Source) $ui = Get-UiRoot $Source; if (-not $ui.Marking -and ($ui.Page -ne $Source.Tag -or $ui.View)) { $ui.Search.Text = ''; Set-MenuPage $ui $Source.Tag } } 'Menu'
    $ui.Buttons['dashboard'] = $ui.Nav['Home']
    # The settings: a page too, but one that is made when it's opened and asks before it goes.
    $settings = New-Object Windows.Controls.RadioButton
    $settings.Style = Get-UiStyle 'NavItem'
    $settings.GroupName = 'Pages'; $settings.Tag = 'settings'
    Set-MenuNavContent $ui $settings 0xE713 'Settings'
    $ui.Buttons['settings'] = $settings
    Add-UiHandler $settings 'Checked' {
        param($Source)
        $ui = Get-UiRoot $Source
        if (-not $ui -or $ui.Marking -or $ui.View.MenuKey -eq 'settings') { return }
        # Not in here: that would last until the settings are closed, and the click with it.
        $go = ${function:Invoke-UiHandler}
        $do = { param($Source) if ($Source.Leaving) { return }; $Source.Search.Text = ''; Invoke-MenuKey $Source 'settings'; Show-MenuMark $Source }
        [void]$Source.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ & $go $ui $null $do 'Menu' }.GetNewClosure())
    } 'Menu'
    [void]$ui.NavBottom.Children.Add($settings)
    # What the search finds, instead of a page.
    $ui.Found = New-Object Windows.Controls.StackPanel
    $ui.Found.Visibility = 'Collapsed'
    [void]$ui.PageHost.Children.Add($ui.Found)

    Add-MenuHome $ui

    $ui.StepStamp = Get-StepStamp $Root
    # Back from the settings, or from the folder of your own steps.
    Add-UiHandler $ui.Window 'Activated' { param($Source) if (Update-MenuSteps $Source.Tag) { $Source.Tag.Cache.Stamp = $null; Update-MenuForm $Source.Tag } } 'Menu'

    # At the bottom, once steps are ticked.
    foreach ($b in @(@('skip', 'Run all but these'), @('only', 'Run only these'))) {
        $button = New-UiButton $b[1]
        $button.Margin = '8,0,0,0'
        Connect-MenuEntry $ui $button $b[0]
        [void]$ui.BarButtons.Children.Add($button)
    }
    Add-UiHandler $ui.ClearTicks 'Click' { param($Source) $ui = Get-UiRoot $Source; foreach ($s in $ui.Steps.Values) { $s.IsChecked = $false }; Update-MenuTicks $ui } 'Menu'

    # What opens over a page (Show-UiView): the button at the top goes back to it, like Alt+Left and the mouse's back
    # button, and closing the window closes it first.
    Add-UiHandler $ui.ViewBack 'Click' { param($Source) $v = (Get-UiRoot $Source).View; if ($v) { $v.Window.Close() } } 'Menu (back)'
    Add-UiHandler $ui.Window 'PreviewMouseDown' {
        param($Source, $E)
        if ("$($E.ChangedButton)" -eq 'XButton1' -and $Source.Tag.View) { $E.Handled = $true; $Source.Tag.View.Window.Close() }
    } 'Menu (back)'
    Add-UiHandler $ui.Window 'Closing' { param($Source, $E) if (-not (Close-UiViews $Source.Tag)) { $E.Cancel = $true } } 'Menu (closing)'

    Add-UiHandler $ui.Search 'TextChanged' { param($Source) Set-MenuSearch (Get-UiRoot $Source) $Source.Text } 'Menu search'
    Add-UiHandler $ui.Window 'PreviewKeyDown' {
        param($Source, $E)
        $ui = $Source.Tag
        if ($ui.Leaving) { return }
        if ($ui.View -and (Test-UiBackKey "$($E.Key)" "$($E.SystemKey)")) { $E.Handled = $true; $ui.View.Window.Close(); return }
        if ($ui.View -and -not $ui.Search.IsKeyboardFocused) { Send-UiEvent $ui.View 'PreviewKeyDown' $E; if ($E.Handled) { return } }
        # Ctrl+F searches; Enter there opens the first result, Esc ends the search, or else closes the window.
        switch ("$($E.Key)") {
            'F' { if ("$([Windows.Input.Keyboard]::Modifiers)" -eq 'Control') { [void]$ui.Search.Focus(); $E.Handled = $true } }
            'Escape' { if ($ui.Search.Text) { $ui.Search.Text = '' } elseif ($ui.View) { return } else { $Source.Close() }; $E.Handled = $true }
            'Return' {
                if (-not $ui.Search.IsKeyboardFocused) { return }
                $E.Handled = $true   # or else it would press the button that Enter is for in what is open over the page
                $first = @($ui.Found.Children | Where-Object { $_ -is [Windows.Controls.Button] })[0]
                if ($first -and $ui.Search.Text.Trim()) { Open-MenuResult $ui $first.Tag }
            }
        }
    } 'Menu'
    # Back from what opened over a page; not before what is in it had the key (an open list closes on Esc).
    Add-UiHandler $ui.Window 'KeyDown' {
        param($Source, $E)
        $v = $Source.Tag.View
        if (-not $v) { return }
        Send-UiEvent $v 'KeyDown' $E
        if (-not $E.Handled -and "$($E.Key)" -eq 'Escape') { $E.Handled = $true; $v.Window.Close() }
        # Enter at the left doesn't press the button that Enter is for in there (Save, say).
        if ("$($E.Key)" -eq 'Return' -and $Source.Tag.NavPanel.IsKeyboardFocusWithin) { $E.Handled = $true }
    } 'Menu'
    # The other pages, while nothing else goes on.
    $ui.Maker = New-Object Windows.Threading.DispatcherTimer 'ApplicationIdle'
    $ui.Maker.Interval = [timespan]::FromMilliseconds(10); $ui.Maker.Tag = $ui
    Add-UiHandler $ui.Maker 'Tick' {
        param($Source)
        $ui = $Source.Tag
        if (-not $ui.ToMake.Count -or $ui.Leaving -or -not $ui.Window.IsVisible) { $Source.Stop() } else { New-MenuPart $ui $ui.ToMake[0] }
    } 'Menu'
    Add-UiHandler $ui.Window 'ContentRendered' { param($Source) $Source.Tag.Maker.Start() } 'Menu'
    Add-UiHandler $ui.Window 'SizeChanged' { param($Source) Set-MenuLayout $Source.Tag $Source.ActualWidth } 'Menu'
    Set-MenuLayout $ui $ui.Window.Width
    Set-MenuPage $ui 'Home'
    $ui
}

# Makes sure that a page has everything on it (or with no $Page: that all have).
function Initialize-MenuPage($Ui, [string]$Page) {
    while ($part = $Ui.ToMake | Where-Object { -not $Page -or $_.Page -eq $Page } | Select-Object -First 1) { New-MenuPart $Ui $part }
}

# Makes one part of a page. With the last one, the page shows what the others do already.
function New-MenuPart($Ui, $Part) {
    [void]$Ui.ToMake.Remove($Part)
    [void](& $Part.Do $Ui $Part.With)
    if (-not $Ui.HomeData -or @($Ui.ToMake | Where-Object { $_.Page -eq $Part.Page }).Count) { return }
    Show-MenuData $Ui $Ui.HomeData
    Show-MenuCleanup $Ui
}

# The title of a page (from Get-MenuPages) and its cards.
function Add-MenuCards($Ui, $About) {
    $page = $Ui.Pages[$About.Name]
    $gap = New-Object Windows.Controls.Border; $gap.Height = 14
    foreach ($c in (New-UiText $About.Name 'Title'), (New-UiText $About.Lead 'Lead'), $gap) { [void]$page.Children.Add($c) }
    if ($About.Name -eq 'Update') { [void]$page.Children.Add((Add-MenuRunCard $Ui)) }
    $group = ''; $cards = 0
    foreach ($i in @(Get-MenuItems $false $false $false | Where-Object { $_.Page -eq $About.Name -and $_.Icon })) {
        if ($i.Group -and $i.Group -ne $group) {
            $group = $i.Group
            $head = New-UiHeading $group
            [void]$page.Children.Add($head)
            if (-not $cards) { $head.Margin = '0,4,0,8' }
        }
        $card = New-MenuCard $i
        $Ui.Helps[$i.Key] = $card.Help; $Ui.Facts[$i.Key] = $card.Fact
        Connect-MenuEntry $Ui $card.Button $i.Key
        [void]$page.Children.Add($card.Root)
        $cards++
    }
    # The status line of the schedule, and of the driver backups.
    if ($About.Name -eq 'This tool') { $Ui.Status = $Ui.Helps['schedule'] }
    if ($About.Name -eq 'Fix and go back') {
        $Ui.Backups = New-UiText '' 'Caption'
        $Ui.Backups.Margin = '0,12,0,0'
        [void]$page.Children.Add($Ui.Backups)
    }
}

# An icon and a word (beside it, or under it in a narrow window), for a button at the left.
function Set-MenuNavContent($Ui, $Button, [int]$Icon, [string]$Text) {
    $row = New-Object Windows.Controls.StackPanel
    [void]$row.Children.Add((New-UiText ([string][char]$Icon) 'Icon'))
    $word = New-UiText $Text
    $word.TextAlignment = 'Center'
    [void]$row.Children.Add($word)
    $Button.Content = $row
    $Ui.NavWords += @{ Row = $row; Word = $word; Button = $Button }   # Set-MenuLayout places them
    [Windows.Automation.AutomationProperties]::SetName($Button, $Text)
}

# Makes a control do what the menu entry $Key does when it's clicked. The first one is Buttons[$Key].
function Connect-MenuEntry($Ui, $Button, [string]$Key) {
    $Button.Tag = $Key
    if ($Button -is [Windows.Controls.Primitives.ToggleButton]) {
        # Not its click: screen readers and voice control switch it without one. Set-MenuView only shows how it is.
        # Without a window (it's closing, and shows only that) nobody switched it: it must not do anything then.
        foreach ($on in 'Checked', 'Unchecked') { Add-UiHandler $Button $on { param($Source) $ui = Get-UiRoot $Source; if ($ui -and -not $ui.Showing) { Invoke-MenuKey $ui $Source.Tag } } 'Menu' }
    } else { Add-UiHandler $Button 'Click' { param($Source) Invoke-MenuKey (Get-UiRoot $Source) $Source.Tag } 'Menu' }
    if (-not $Ui.Buttons[$Key]) { $Ui.Buttons[$Key] = $Button }
    if ($Key -in 'update', 'check', 'cleanup', 'only', 'skip') { $Ui.Runners += $Button }
}

# The card of a menu entry (New-UiCard).
function New-MenuCard($Item, [string]$Fact) {
    $end = if ($Item.Button) { @{ ButtonText = $Item.Button; Accent = [bool]$Item.Accent } } elseif ($Item.Switch) { @{ Switch = $true } } else { @{ Chevron = $true } }
    New-UiCard -Icon $Item.Icon -Title $Item.Title -Help $Item.Help -Fact $Fact @end
}

# The card that says how far a run is, with the button to stop it. (Hidden while there is none.)
function Add-MenuRunCard($Ui) {
    $card = ConvertFrom-UiXaml @'
<Border Visibility="Collapsed" Margin="0,0,0,4"><DockPanel Margin="16,14">
  <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" Margin="16,0,0,0" VerticalAlignment="Center"><Button x:Name="Show" Content="Show the run"/><Button x:Name="Stop" Margin="8,0,0,0" Content="Stop the run"/></StackPanel>
  <StackPanel VerticalAlignment="Center"><TextBlock x:Name="Text" Margin="0,0,0,8" TextWrapping="Wrap"/><ProgressBar x:Name="Progress" AutomationProperties.Name="Steps done"/><TextBlock x:Name="Note" Margin="0,8,0,0"/></StackPanel>
</DockPanel></Border>
'@
    $card.Style = Get-UiStyle 'CardBorder'
    $stop = $card.FindName('Stop')
    $card.FindName('Note').Style = Get-UiStyle 'Caption'
    Connect-MenuEntry $Ui $stop 'stop'
    Connect-MenuEntry $Ui $card.FindName('Show') 'progress'
    $Ui.RunCards += @{ Root = $card; Text = $card.FindName('Text'); Progress = $card.FindName('Progress'); Note = $card.FindName('Note'); Stop = $stop }
    $card
}

# Home: a headline, the last run, the two buttons (or the run going on), and below them what
# Set-MenuHome makes.
function Add-MenuHome($Ui) {
    $page = $Ui.Pages['Home']
    $Ui.Headline = New-UiText '' 'Title'
    [Windows.Automation.AutomationProperties]::SetLiveSetting($Ui.Headline, 'Polite')
    # Good, or not: its colour and icon, before the words.
    $Ui.HeadMark = New-UiText '' 'Icon'
    $Ui.HeadMark.FontSize = 24; $Ui.HeadMark.Margin = '0,4,12,0'
    $headRow = New-Object Windows.Controls.DockPanel
    [void]$headRow.Children.Add($Ui.HeadMark); [void]$headRow.Children.Add($Ui.Headline)
    $Ui.LastRun = New-UiText '' 'Lead'
    $Ui.LastRun.HorizontalAlignment = 'Left'
    $Ui.HomeActions = New-Object Windows.Controls.WrapPanel
    $Ui.HomeActions.Margin = '0,14,0,0'
    $update = New-UiButton 'Update everything' 'AccentButton' 0xE895
    $check = New-UiButton 'Check what would update'
    foreach ($b in @(@($update, 'update'), @($check, 'check'))) {
        $b[0].Margin = '0,0,8,8'
        Connect-MenuEntry $Ui $b[0] $b[1]
        [void]$Ui.HomeActions.Children.Add($b[0])
    }
    $Ui.HomeNote = New-UiText 'Updates Windows and your apps, checks the PC and cleans up; usually takes 5-30 minutes. The check installs nothing.' 'Caption'
    $Ui.HomeNote.Margin = '0,0,0,16'
    $run = Add-MenuRunCard $Ui
    $run.Margin = '0,14,0,16'
    $Ui.HomeBody = New-Object Windows.Controls.StackPanel
    $Ui.Notice = New-Object Windows.Controls.StackPanel   # Set-MenuNotice
    foreach ($c in $Ui.Notice, $headRow, $Ui.LastRun, $Ui.HomeActions, $Ui.HomeNote, $run, $Ui.HomeBody) { [void]$page.Children.Add($c) }
}

# The steps to tick, on the Update page. Reading them, what's around them and each group of them are parts of their
# own, so that none holds up the window for long.
function Add-MenuSteps($Ui) { $Ui.ToMake.Insert(0, @{ Page = 'Update'; Do = 'Add-MenuStepCard'; With = @(Get-AllSteps $Ui.Root) }) }

# What's around the steps to tick. $Definitions: from Get-AllSteps.
function Add-MenuStepCard($Ui, $Definitions) {
    $page = $Ui.Pages['Update']
    $top = New-Object Windows.Controls.DockPanel
    $top.Margin = '0,20,0,0'
    $link = New-UiButton 'See which ones run on this PC' 'LinkButton'
    [Windows.Controls.DockPanel]::SetDock($link, 'Right')
    Connect-MenuEntry $Ui $link 'list'
    $head = New-UiHeading 'Choose steps'
    $head.Margin = '0'
    [void]$top.Children.Add($link); [void]$top.Children.Add($head)
    $lead = New-UiText 'A run does all of these, one after another, and passes over tools this PC does not have. Tick some to run only those, or all but those. Point at one for how it went last time.' 'Caption'
    $lead.Margin = '0,2,0,8'
    $card = New-Object Windows.Controls.Border
    $card.Style = Get-UiStyle 'CardBorder'; $card.Padding = '16,4,16,8'
    $all = New-Object Windows.Controls.StackPanel
    $card.Child = $all
    $at = 0
    foreach ($g in Get-StepGroups $Definitions) { $Ui.ToMake.Insert($at++, @{ Page = 'Update'; Do = 'Add-MenuStepGroup'; With = @{ Group = $g; Panel = $all; Definitions = $Definitions } }) }
    # What is wrong with the files of your own steps.
    $wrong = @(foreach ($p in @($Run.StepProblems | Where-Object { $_ })) { $t = New-UiText $p 'Caption' 'Warning'; $t.Margin = '0,0,0,8'; $t })
    $Ui.StepParts = @($top, $lead) + $wrong + $card
    foreach ($p in $Ui.StepParts) { [void]$page.Children.Add($p) }
}

# One group of the steps to tick: $With.Group (from Get-StepGroups) in $With.Panel.
function Add-MenuStepGroup($Ui, $With) {
    $name = New-UiText $With.Group.Name
    $name.FontWeight = 'SemiBold'; $name.Margin = '0,10,0,0'
    $about = New-UiText $With.Group.About 'Caption'
    $about.Margin = '0,0,0,10'
    $grid = New-Object Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2
    $boxes = @(foreach ($s in $With.Group.Steps) {
        $def = @($With.Definitions | Where-Object { $_.Name -eq $s })[0]
        $does = if ($def.Help) { "$($def.Help)" } else { Get-StepHelp $s "$($def.File)" "$($def.Own)" }
        $box = New-UiPart 'StepBox'   # its tooltip, when it last ran and how that went, is from Show-MenuData
        $words = $box.Content.Children
        $words[0].Text = $s; $words[1].Text = $does
        $box.Tag = $s
        [Windows.Automation.AutomationProperties]::SetName($box, $s)
        [Windows.Automation.AutomationProperties]::SetHelpText($box, $does)
        $Ui.Steps[$s] = $box
        [void]$grid.Children.Add($box)
        $box
    })
    foreach ($on in 'Checked', 'Unchecked') { Add-UiHandler $boxes $on { param($Source) Update-MenuTicks (Get-UiRoot $Source) } 'Menu' }
    foreach ($c in $name, $about, $grid) { [void]$With.Panel.Children.Add($c) }
}

# Changes when the steps may have: the settings (ExtraSteps) or the files in my-steps.
function Get-StepStamp([string]$Root) {
    $files = @(Get-Item -LiteralPath (Get-LocalSettingsPath $Root) -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath (Join-Path $Root $OwnStepsName) -Filter '*.ps1' -File -ErrorAction SilentlyContinue)
    ($files | ForEach-Object { "$($_.Name) $($_.LastWriteTimeUtc.Ticks)" }) -join '|'
}

# Lists the steps again when they changed; what was ticked stays ticked. True when they did. (While the Update page
# isn't made yet, it's made with the new ones.)
function Update-MenuSteps($Ui) {
    $stamp = Get-StepStamp $Ui.Root
    if ($Ui.StepStamp -eq $stamp) { return $false }
    $Ui.StepStamp = $stamp
    Update-RunSettings $Ui.Root
    if (@($Ui.ToMake | Where-Object { $_.Do -eq 'Add-MenuSteps' }).Count) { return $true }
    Initialize-MenuPage $Ui 'Update'
    $ticked = @(Get-MenuTicks $Ui)
    foreach ($p in $Ui.StepParts) { $Ui.Pages['Update'].Children.Remove($p) }
    $Ui.Steps = [ordered]@{}
    Add-MenuSteps $Ui
    Initialize-MenuPage $Ui 'Update'
    foreach ($n in $ticked) { if ($Ui.Steps[$n]) { $Ui.Steps[$n].IsChecked = $true } }
    Update-MenuTicks $Ui
    $true
}

# The names of the steps ticked.
function Get-MenuTicks($Ui) { [string[]]@($Ui.Steps.Keys | Where-Object { $Ui.Steps[$_].IsChecked }) }

# The bar at the bottom: there on the Update page while steps are ticked.
function Update-MenuTicks($Ui) {
    $n = @(Get-MenuTicks $Ui).Count
    $Ui.Bar.Visibility = if ($n -and $Ui.Page -eq 'Update' -and -not $Ui.View -and -not $Ui.Search.Text.Trim()) { 'Visible' } else { 'Collapsed' }
    Set-UiLiveText $Ui.Ticked "$n step$(if ($n -ne 1) { 's' }) ticked"
}

# Shows a page.
function Set-MenuPage($Ui, [string]$Page) {
    if (-not (Close-UiViews $Ui)) { Show-MenuMark $Ui; return }
    Initialize-MenuPage $Ui $Page
    $Ui.Page = $Page
    foreach ($p in $Ui.Pages.Keys) { $Ui.Pages[$p].Visibility = if ($p -eq $Page) { 'Visible' } else { 'Collapsed' } }
    $Ui.Found.Visibility = 'Collapsed'
    $Ui.Nav[$Page].IsChecked = $true
    $Ui.Scroll.ScrollToTop()
    Update-MenuTicks $Ui
    if ($Page -ne 'Home' -and $Ui.HomeData.HomeOnly) { Update-MenuForm $Ui }   # opened before it was filled in
}

# The page, or what opened over it, whose way back is at the top (called by Show-UiView and Hide-UiView).
function Show-UiViewPlace($Ui) {
    $view = [bool]$Ui.View
    $Ui.Waits = $false; $Ui.Wait.Visibility = 'Collapsed'; $Ui.Wait.Children.Clear()   # Show-MenuWait
    $Ui.ViewPlace.Visibility = if ($view) { 'Visible' } else { 'Collapsed' }
    $Ui.Scroll.Visibility = if ($view) { 'Collapsed' } else { 'Visible' }
    Show-MenuMark $Ui
    if ($view) {
        $Ui.ViewBack.Visibility = if ($Ui.View.MenuKey) { 'Collapsed' } else { 'Visible' }   # the marks at the left say it
        # Where it goes: the page, or the one this was opened from ('Update windows - step logs').
        $to = if ($Ui.View.Under) { $name = "$($Ui.View.Under.Window.Title)" -replace '^Update Windows - '; $name.Substring(0, 1).ToUpper() + $name.Substring(1) } else { $Ui.Page }
        $Ui.ViewBackText.Text = $to
        [Windows.Automation.AutomationProperties]::SetName($Ui.ViewBack, "Back to $to")
        $Ui.ViewBack.ToolTip = "Back to $to (Alt+Left)"
        $Ui.Bar.Visibility = 'Collapsed'
    } else { Update-MenuTicks $Ui }
}

# Marks at the left what is shown: the page, or the settings (which have a search of their own: in a narrow window it would
# be right under this one).
function Show-MenuMark($Ui) {
    $key = $Ui.View.MenuKey
    $mark = if ($key) { $Ui.Buttons[$key] } elseif ("$($Ui.Found.Visibility)" -ne 'Visible') { $Ui.Nav[$Ui.Page] }
    $Ui.Marking = $true
    try { if ($mark) { $mark.IsChecked = $true } else { foreach ($n in @($Ui.Nav.Values) + $Ui.Buttons['settings']) { $n.IsChecked = $false } } } finally { $Ui.Marking = $false }
    $Ui.SearchTop.Visibility = if ($Ui.Compact -and -not $key) { 'Visible' } else { 'Collapsed' }
}

# Alt+Left (Alt makes it a system key), or a keyboard's own back key.
function Test-UiBackKey([string]$Key, [string]$SystemKey) { $Key -eq 'BrowserBack' -or ($Key -eq 'System' -and $SystemKey -eq 'Left') }

# Until what the window was opened for is there: a quiet spinner in the page's place.
function Show-MenuWait($Ui) {
    $Ui.Waits = $true
    $text = New-UiText 'Opening...'
    $text.HorizontalAlignment = 'Center'; $text.Margin = '0,18,0,0'
    [void]$Ui.Wait.Children.Add((New-UiSpinner 48)); [void]$Ui.Wait.Children.Add($text)
    $Ui.Wait.Visibility = 'Visible'; $Ui.Scroll.Visibility = 'Collapsed'
}

# Narrow windows: the pages' names small under their icons, and the search above the page.
function Set-MenuLayout($Ui, [double]$Width) {
    $compact = $Width -lt 960
    if ($Ui.Compact -eq $compact) { return }
    $Ui.Compact = $compact
    $Ui.NavColumn.Width = New-Object Windows.GridLength $(if ($compact) { 88 } else { 248 })
    $Ui.NavPanel.Margin = if ($compact) { '4,8,4,4' } else { '8,8,8,4' }
    foreach ($w in $Ui.NavWords) {
        $w.Row.Orientation = if ($compact) { 'Vertical' } else { 'Horizontal' }
        $w.Row.Width = if ($compact) { 56 } else { [double]::NaN }
        $w.Row.Children[0].HorizontalAlignment = if ($compact) { 'Center' } else { 'Left' }
        $w.Word.Margin = if ($compact) { '0,4,0,0' } else { '14,0,0,0' }
        $w.Word.FontSize = if ($compact) { 11 } else { 14 }
        $w.Word.TextWrapping = if ($compact) { 'Wrap' } else { 'NoWrap' }
        $w.Button.Height = if ($compact) { [double]::NaN } else { 36 }
        $w.Button.MinHeight = if ($compact) { 52 } else { 0 }
    }
    $from, $to = if ($compact) { $Ui.SearchPlace, $Ui.SearchTop } else { $Ui.SearchTop, $Ui.SearchPlace }
    if ($from.Children.Contains($Ui.SearchBox)) { $from.Children.Remove($Ui.SearchBox) }
    if (-not $to.Children.Contains($Ui.SearchBox)) { [void]$to.Children.Add($Ui.SearchBox) }
    $Ui.SearchPlace.Visibility = if ($compact) { 'Collapsed' } else { 'Visible' }
    $Ui.SearchTop.Visibility = if ($compact -and -not $Ui.View.MenuKey) { 'Visible' } else { 'Collapsed' }
}

# Other words people use for what an entry does, so that the search finds it.
$MenuWords = @{
    update = 'upgrade patch install software drivers'; check = 'available new versions'; stop = 'cancel abort'
    cleanup = 'disk full storage delete junk cache recycle bin free up'; unused = 'uninstall remove programs software'
    duplicates = 'copies double disk full'; biggest = 'large disk full storage games'; startup = 'slow boot autostart speed launch'
    olddrivers = 'graphics nvidia amd'; report = 'results log'; logs = 'error failed why'; support = 'help problem bug'
    undo = 'undo downgrade broke broken previous crash'; restore = 'undo rollback broke broken system'
    reinstall = 'new pc move backup apps list'; gaming = 'xbox game pass'; tray = 'clock notification area'
    schedule = 'automatic weekly time wake'; doctor = 'problem not working diagnose'; newversion = 'upgrade update this tool'
    extra = 'add more tools scoop rust office dell lenovo hp developer'; unmanaged = 'missing not updated manual website software apps'
    ownsteps = 'custom script add more'
    uninstall = 'delete'; settings = 'options preferences phone notifications quiet hours restart battery exclude skip'
}

# The menu entries with all the words of $Text in their title, label, help or page, or in $MenuWords.
function Find-MenuItems([string]$Text) {
    $words = @($Text -split '\s+' | Where-Object { $_ })
    if (-not $words.Count) { return @() }
    @(Get-MenuItems $false | Where-Object {
        $all = "$($_.Title) $($_.Label) $($_.Help) $($_.Page) $($MenuWords[$_.Key])"
        -not @($words | Where-Object { $all.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count
    })
}

# Shows the entries found instead of the page, or with nothing to look for, the page again.
function Set-MenuSearch($Ui, [string]$Text) {
    if (-not $Text.Trim()) { if ($Ui.Found.Visibility -eq 'Visible') { Set-MenuPage $Ui $Ui.Page }; return }
    if (-not (Close-UiViews $Ui)) { $Ui.Search.Text = ''; return }
    foreach ($p in $Ui.Pages.Values) { $p.Visibility = 'Collapsed' }
    foreach ($n in $Ui.Nav.Values) { $n.IsChecked = $false }
    $found = @(Find-MenuItems $Text)
    $Ui.Found.Children.Clear()
    # The steps with it too, to tick on the Update page.
    Initialize-MenuPage $Ui 'Update'
    $words = @($Text -split '\s+' | Where-Object { $_ })
    $steps = @($Ui.Steps.Keys | Where-Object { $all = "$_ $([Windows.Automation.AutomationProperties]::GetHelpText($Ui.Steps[$_]))"; -not @($words | Where-Object { $all.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -lt 0 }).Count } | Where-Object { @($found | ForEach-Object { $_.Title }) -notcontains $_ } | Select-Object -First 6)
    $title = New-UiText $(if ($found.Count + $steps.Count) { "$($found.Count + $steps.Count) found" } else { 'Nothing found' }) 'Title'
    $title.Margin = '0,0,0,14'
    [void]$Ui.Found.Children.Add($title)
    if (-not ($found.Count + $steps.Count)) { [void]$Ui.Found.Children.Add((New-UiText 'Try another word, or look in the settings.' 'Lead')) }
    foreach ($i in $found) {
        $icon = if ($i.Icon) { $i.Icon } elseif ($i.Key -eq 'settings') { 0xE713 } elseif ($i.Key -eq 'dashboard') { 0xE80F } else { 0xE895 }
        $card = New-UiCard -Icon $icon -Title $(if ($i.Title) { $i.Title } else { $i.Label }) -Help $i.Help -Fact $(if (Test-MenuOpens $i) { 'Opens now' } else { "On $($i.Page)" }) -Chevron
        $card.Root.Tag = $i.Key
        Add-UiHandler $card.Root 'Click' { param($Source) Open-MenuResult (Get-UiRoot $Source) $Source.Tag } 'Menu search'
        [void]$Ui.Found.Children.Add($card.Root)
    }
    foreach ($s in $steps) {
        $card = New-UiCard -Icon 0xE73E -Title $s -Help "$([Windows.Automation.AutomationProperties]::GetHelpText($Ui.Steps[$s])). A step of every run; tick it on the Update page to run it alone." -Fact 'On Update' -Chevron
        $card.Root.Tag = $s
        Add-UiHandler $card.Root 'Click' {
            param($Source)
            $u = Get-UiRoot $Source
            $u.Search.Text = ''
            Set-MenuPage $u 'Update'
            Update-UiNow; $u.Steps[$Source.Tag].BringIntoView(); [void]$u.Steps[$Source.Tag].Focus()
        } 'Menu search'
        [void]$Ui.Found.Children.Add($card.Root)
    }
    if (@($found | ForEach-Object { $_.Key }) -notcontains 'settings') {
        $card = New-UiCard -Icon 0xE713 -Title "Look for `"$($Text.Trim())`" in the settings" -Help 'Opens the settings, which have a search of their own.' -Chevron
        Add-UiHandler $card.Root 'Click' { param($Source) Open-MenuResult (Get-UiRoot $Source) 'settings' } 'Menu search'
        [void]$Ui.Found.Children.Add($card.Root)
    }
    $Ui.Found.Visibility = 'Visible'
    $Ui.Scroll.ScrollToTop()
    Update-MenuTicks $Ui
}

# Whether a click on a search result opens the entry itself, instead of the page it's on.
function Test-MenuOpens($Item) { [bool]($Item.Key -eq 'settings' -or ($Item.Icon -and -not $Item.Button -and -not $Item.Switch)) }

# Opens a search result: its window, or for what a click would start or switch, the page it's on.
function Open-MenuResult($Ui, [string]$Key) {
    $item = Get-MenuItems $false | Where-Object { $_.Key -eq $Key }
    $Ui.Search.Text = ''
    if (Test-MenuOpens $item) { Invoke-MenuKey $Ui $Key; return }
    Set-MenuPage $Ui $item.Page
    $target = if ($Key -in 'only', 'skip', 'stop', 'progress') { @($Ui.Steps.Values)[0] } elseif ($Key -in 'update', 'check') { @($Ui.Runners | Where-Object { $_.Tag -eq $Key })[-1] } else { $Ui.Buttons[$Key] }
    if ($target) { Update-UiNow; $target.BringIntoView(); [void]$target.Focus() }
}

# ----- What the window shows -----

# What Clean up's cards say at the right, from what runs saved: key -> text (none when not known).
function Get-MenuFacts([string]$LogRoot) {
    $facts = @{}
    try {
        $s = Read-UnusedAppsState $LogRoot
        $apps = @(if ($s) { (Select-StillInstalledApps $s).Apps })
        if ($apps.Count) { $facts.unused = "$($apps.Count) app$(if ($apps.Count -ne 1) { 's' }), $(Format-Size ($apps | Measure-Object Bytes -Sum).Sum)" }
    } catch { }
    try {
        $groups = @((Get-StepState 'duplicate-files').Groups | Where-Object { $_ })
        $extra = ($groups | ForEach-Object { @($_.Paths).Count - 1 } | Measure-Object -Sum).Sum
        if ($extra) { $facts.duplicates = "$extra extra cop$(if ($extra -eq 1) { 'y' } else { 'ies' }), $(Format-Size ($groups | Measure-Object Wasted -Sum).Sum)" }
    } catch { }
    try {
        $last = @(Get-CleanupRecords $LogRoot)[0]
        if ($last) { $facts.cleanups = $last.When.ToString($(if ($last.When.Year -eq (Get-Date).Year) { 'd MMMM' } else { 'd MMMM yyyy' }), [Globalization.CultureInfo]::InvariantCulture) }
    } catch { }
    $facts
}

# What a step's newest log says to do about its warnings: the first one, and how many more there are.
# '' when it has none.
function Get-StepAdvice([string]$LogRoot, [string]$Step) {
    try {
        $log = Get-ChildItem -LiteralPath (Join-Path $LogRoot $Step) -Recurse -Filter '*.log' -File -ErrorAction Stop | Sort-Object Name | Select-Object -Last 1
        if (-not $log) { return '' }
        $warnings = @()
        foreach ($line in Get-Content -LiteralPath $log.FullName -Tail 1000 -Encoding UTF8) {
            if ($line -like '===== Run started*') { $warnings = @() } elseif ($line -match '^WARNING: (.+)$') { $warnings += $Matches[1].Trim() }
        }
        if (-not $warnings.Count) { return '' }
        $first = $warnings[0]
        if ($first.Length -gt 220) { $first = $first.Substring(0, 220) -replace '\s+\S*$', '...' }
        "$first$(if ($warnings.Count -gt 1) { " (And $($warnings.Count - 1) more, in its log.)" })"
    } catch { '' }
}

# The schedule in words, for its switch. $Status: Get-UpdateTaskStatus.
function Get-ScheduleText([bool]$Scheduled, $NextRun, [string]$Status) {
    if (-not $Scheduled) { return 'Off: updates run only when you start them. On: they also run by themselves, on the days and time in the settings.' }
    $text = if ($NextRun) { "Runs by itself. Next: $((Format-When $NextRun) -replace '^on ', '')." } elseif ($Status -match 'Disabled') { 'Switched off in Windows'' Task Scheduler, so nothing runs by itself now.' } else { 'Runs by itself.' }
    # 0: fine; 267009 and 267011: running now, not run yet.
    if ($Status -match 'result (-?\d+)\)' -and $Matches[1] -notin '0', '267009', '267011') {
        $code = $Matches[1]
        $text += if ($code -eq '-2147020576') { " Windows didn't start the last one, for example because the PC was on battery." }
                 elseif ($code -like '-*') { " Windows couldn't start or finish the last one (code 0x$('{0:X8}' -f [int]$code)). Check this setup, below, may say why." }
                 else { " The last one ended with an error (code $code); see its report." }
    }
    "$text The days and time are in the settings, under Schedule."
}

# Everything Set-MenuView shows: Scheduled, Desktop, Tray (whether they're on), Status (the schedule),
# NextRun (a date, or $null), Backups (the driver backups' line), Running, Progress (Get-RunProgress),
# LastRunText (Get-LastRunText), LastSteps and LastUpdates (how many in the last run; $null: not known),
# Tips (Get-StepTips), Facts (Get-MenuFacts), Dashboard (Get-DashboardData), Advice (step with a
# warning -> Get-StepAdvice).
# What comes from the runs' files is read again only when history.csv changed ($Ui.Cache), or
# $Ui.Cache.Stamp was cleared; the drives' free space every minute.
# -HomeOnly: without what only the other pages show (Tips, Facts, Backups), so the window opens sooner.
function Get-MenuData($Ui, [switch]$HomeOnly) {
    $c = $Ui.Cache
    $file = Get-Item -LiteralPath (Get-HistoryPath) -ErrorAction SilentlyContinue
    $stamp = if ($file) { "$($file.LastWriteTimeUtc.Ticks) $($file.Length) $((Get-Date).Date.Ticks)" } else { 'none' }
    $new = $c.Stamp -ne $stamp
    if ($new) {
        $c.Stamp = $stamp
        $c.History = @(Get-RunHistory)
        $c.Tips = $null; $c.Facts = $null
        $newest = @(Get-LastRunRows $c.History)
        $c.LastRunText = Get-LastRunText $newest
        $last = if ($newest.Count) { $newest[0].Run }
        $c.LastSteps = $newest.Count
        $c.LastUpdates = $null
        try {
            $row = $null
            foreach ($r in @(Get-TrendRows)) { if ($r.Measure -eq 'Apps updated' -and $r.Run -eq $last) { $row = $r } }
            if ($row) { $c.LastUpdates = [int][double]::Parse($row.Value, [Globalization.CultureInfo]::InvariantCulture) }
        } catch { }
    }
    $read = $new
    if (-not $c.DrivesAt -or ((Get-Date) - $c.DrivesAt).TotalSeconds -ge 60) {
        $c.Drives = @(try { Get-DiskSpace } catch { })
        $c.DrivesAt = Get-Date
        $new = $true
    }
    if ($new) { $c.Dashboard = Get-DashboardData $Run.LogRoot $c.History $c.Drives $Run.Settings }
    if ($read) {
        $c.Advice = @{}
        foreach ($p in @($c.Dashboard.Problems | Where-Object { $_ -and "$($_.Status)" -notlike 'FAILED*' })) { $c.Advice[$p.Step] = Get-StepAdvice $Run.LogRoot $p.Step }
    }
    if (-not $HomeOnly) {
        if (-not $c.Tips) { $c.Tips = Get-StepTips $c.History }
        if (-not $c.Facts) { $c.Facts = Get-MenuFacts $Run.LogRoot }
    }
    $running = Test-RunInProgress
    $status = "$(Get-UpdateTaskStatus)"
    @{
        HomeOnly = [bool]$HomeOnly
        Scheduled = [bool](Get-UpdateTask)
        Desktop = Test-Shortcut 'Desktop'; Tray = Test-Shortcut 'Tray'; Ready = [bool](Get-StandbyTask $Ui.Root)
        Status = $status
        NextRun = $(if ($status -match 'next run \S+ (\d{4}-\d\d-\d\d \d\d\D\d\d)') { ConvertTo-RunTime $Matches[1] })
        Backups = $(if (-not $HomeOnly) { "$(Get-DriverBackupsText $Run.LogRoot)" })
        Running = $running; Progress = $(if ($running) { Get-RunProgress $Run.LogRoot })
        LastRunText = $c.LastRunText; LastSteps = $c.LastSteps; LastUpdates = $c.LastUpdates
        Notice = Get-VersionNotice $Ui.Root
        Tips = $c.Tips; Facts = $c.Facts; Dashboard = $c.Dashboard; Advice = $c.Advice
    }
}

function Get-LookText([int]$Count) { "$Count thing$(if ($Count -eq 1) { ' needs' } else { 's need' }) a look" }

# The colour and icon that go with Home's headline ($null: none yet).
function Get-MenuHeadlineTone($Dashboard) {
    if (-not $Dashboard.LastRun) { return $null }
    if (@($Dashboard.Problems | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count) { @{ Tone = 'Bad'; Icon = 0xEA39 } }
    elseif (@($Dashboard.Problems | Where-Object { $_ }).Count -or (Test-LongSinceRun $Dashboard.LastRun)) { @{ Tone = 'Warning'; Icon = 0xE7BA } }
    elseif (@($Dashboard.NotChecked) -contains 'Security') { @{ Tone = 'Text2'; Icon = 0xE946 } }
    else { @{ Tone = 'Good'; Icon = 0xEC61 } }
}

# Home's headline, from Get-DashboardData.
function Get-MenuHeadline($Dashboard) {
    if (-not $Dashboard.LastRun) { return 'No runs yet' }
    $problems = @($Dashboard.Problems)
    $failed = @($problems | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count
    if ($failed) { "$failed step$(if ($failed -ne 1) { 's' }) failed$(if ($problems.Count -gt $failed) { ", $(Get-LookText ($problems.Count - $failed))" })" }
    elseif ($problems.Count) { "Nothing failed, $(Get-LookText $problems.Count)" }
    elseif (Test-LongSinceRun $Dashboard.LastRun) { 'No run in the last 30 days' }
    elseif (@($Dashboard.NotChecked) -contains 'Security') { 'Not everything has been checked yet' }
    else { 'Everything is fine' }
}

# What $Data (Get-MenuData) says on the other pages than Home, as far as they are made.
function Set-MenuPagesView($Ui, [hashtable]$Data) {
    # The switches: on or off, and as tooltip what a click will do. One just clicked waits for its
    # window to do the work, instead of jumping back meanwhile.
    foreach ($i in $(if ($Ui.Status) { Get-MenuItems $Data.Scheduled $Data.Desktop $Data.Tray -Ready $Data.Ready | Where-Object { $_.Switch } })) {
        $on = switch ($i.Key) { 'schedule' { $Data.Scheduled } 'desktop' { $Data.Desktop } 'tray' { $Data.Tray } 'ready' { $Data.Ready } }
        $wait = $Ui.Pending[$i.Key]
        if ($wait -and ($wait.On -eq $on -or (Get-Date) -ge $wait.Until)) { $Ui.Pending.Remove($i.Key); $wait = $null }
        $Ui.Showing = $true
        try { $Ui.Buttons[$i.Key].IsChecked = if ($wait) { $wait.On } else { [bool]$on } } finally { $Ui.Showing = $false }
        $Ui.Buttons[$i.Key].ToolTip = "$($i.Label). $($i.Help)"
    }
    if ($Ui.Status) { $Ui.Status.Text = Get-ScheduleText $Data.Scheduled $Data.NextRun $Data.Status }
    if ($Ui.Backups) { $Ui.Backups.Text = if ($Data.Backups) { "$($Data.Backups) They are copies of the drivers from before an update, in case a new one is bad. If a device stopped working after an update, try Restore points above first; the copies, in $(Join-Path $Run.LogRoot 'Driver backups'), are for someone who helps you." } else { '' } }
    foreach ($k in 'unused', 'duplicates', 'cleanups') { if ($Ui.Facts[$k]) { $Ui.Facts[$k].Text = "$($Data.Facts[$k])" } }
    foreach ($s in $Ui.Steps.Keys) { $Ui.Steps[$s].ToolTip = if ($Data.Tips[$s]) { $Data.Tips[$s] } else { 'Not run yet.' } }
}

# Shows $Data (Get-MenuData) on the pages, as far as they are made: the switches, the steps and the run going on.
function Show-MenuData($Ui, [hashtable]$Data) {
    if (-not $Data.HomeOnly) { Set-MenuPagesView $Ui $Data }
    # A run going on: how far it is instead of the buttons, and nothing that would start another.
    $running = [bool]$Data.Running
    $p = $Data.Progress
    foreach ($card in $Ui.RunCards) {
        $card.Root.Visibility = if ($running) { 'Visible' } else { 'Collapsed' }
        $text = if ($p) { Format-RunProgress $p } else { 'It is getting ready.' }
        $card.Text.Text = $text.Substring(0, 1).ToUpper() + $text.Substring(1)
        $card.Progress.Visibility = if ($p) { 'Visible' } else { 'Collapsed' }
        if ($p) { $card.Progress.Maximum = [math]::Max(1, [int]$p.Total); $card.Progress.Value = [int]$p.Number }
        $about = if ($p) { Get-StepHelp $p.Step }
        $card.Note.Text = "$(if ($about) { "This step: $($about.Substring(0, 1).ToLower())$($about.Substring(1)). " })You can use the PC meanwhile. Show the run says more."
        $card.Stop.IsEnabled = $running
    }
    foreach ($b in $Ui.Runners) {
        $b.IsEnabled = -not $running
        $b.ToolTip = if ($running) { 'A run is going on. This works again once it has finished.' } else { $null }
    }
}

# Shows $Data (Get-MenuData) in the window.
function Set-MenuView($Ui, [hashtable]$Data) {
    Show-MenuData $Ui $Data
    $running = [bool]$Data.Running
    $p = $Data.Progress
    foreach ($x in $Ui.HomeActions, $Ui.HomeNote) { $x.Visibility = if ($running) { 'Collapsed' } else { 'Visible' } }
    $d = $Data.Dashboard
    $Ui.Headline.Text = if ($p) { "Running: $($p.Step)" } elseif ($running) { 'A run is going on' } else { Get-MenuHeadline $d }
    $tone = if (-not $running) { Get-MenuHeadlineTone $d }
    $Ui.HeadMark.Visibility = if ($tone) { 'Visible' } else { 'Collapsed' }
    if ($tone) { $Ui.HeadMark.Text = [string][char]$tone.Icon; Set-UiColor $Ui.HeadMark 'Foreground' $tone.Tone }
    $Ui.LastRun.Text = if ($d.LastRun) {
        "Last run $(Format-RunWhen $d.LastRun). $($Data.LastSteps) step$(if ($Data.LastSteps -ne 1) { 's' })" +
        $(if ($null -ne $Data.LastUpdates) { ", $($Data.LastUpdates) update$(if ($Data.LastUpdates -ne 1) { 's' }) installed" }) + '.'
    } else { 'Press Update everything: the first run also checks the PC, and what it finds shows here.' }
    $Ui.LastRun.ToolTip = if ($d.LastRun) { $Data.LastRunText }

    Set-MenuNotice $Ui $Data.Notice
    # The rest of Home is made again only when it changed, so the keyboard's place in it isn't lost.
    $Ui.HomeData = $Data
    $shown = "$(ConvertTo-Json @($d.Health, $d.Fresh, $d.LastRun, $d.Problems, $d.Drives, $Data.Advice) -Depth 5 -Compress) $($Data.NextRun) $($Data.Scheduled) $("$($Data.Status)" -match 'Disabled') $($d.NotChecked) $($Ui.AllProblems) $((Get-Date).Date.Ticks)"
    if ($shown -ne $Ui.HomeShown) { $Ui.HomeShown = $shown; Set-MenuHome $Ui $Data }
}

# At the top of Home: that this version is new, or that a new one wasn't installed (Get-VersionNotice).
function Set-MenuNotice($Ui, $Notice) {
    $shown = if ($Notice) { "$($Notice.Kind) $($Notice.Title)" } else { '' }
    if ($shown -eq "$($Ui.NoticeShown)") { return }
    $Ui.NoticeShown = $shown
    $Ui.Notice.Children.Clear()
    if (-not $Notice) { return }
    $row = New-Object Windows.Controls.StackPanel
    $row.Orientation = 'Horizontal'
    $do = New-UiButton $(if ($Notice.Kind -eq 'waiting') { 'Try again' } else { "See what's new" })
    $do.Tag = if ($Notice.Kind -eq 'waiting') { 'newversion' } else { 'whatsnew' }
    Add-UiHandler $do 'Click' { param($Source) Invoke-MenuKey (Get-UiRoot $Source) $Source.Tag } 'Menu'
    [void]$row.Children.Add($do)
    if ($Notice.Kind -eq 'updated') {
        $hide = New-UiButton 'Hide'
        $hide.Margin = '8,0,0,0'
        Add-UiHandler $hide 'Click' { param($Source) $ui = Get-UiRoot $Source; Set-VersionSeen $ui.Root; Set-MenuNotice $ui $null } 'Menu'
        [void]$row.Children.Add($hide)
    }
    $card = New-UiCard -Icon $(if ($Notice.Kind -eq 'waiting') { 0xE7BA } else { 0xE781 }) -Title $Notice.Title -Help $Notice.Help -Control $row
    $card.Root.Margin = '0,0,0,16'
    [void]$Ui.Notice.Children.Add($card.Root)
}

# The health card, what needs a look, the drives and the next run.
function Set-MenuHome($Ui, [hashtable]$Data) {
    $d = $Data.Dashboard
    $body = $Ui.HomeBody
    $body.Children.Clear()
    [void]$body.Children.Add((New-MenuHealthCard $Ui $d))

    $head = New-UiHeading 'Needs a look'
    [void]$body.Children.Add($head)
    $problems = @($d.Problems | Where-Object { $_ } | Sort-Object { "$($_.Status)" -notlike 'FAILED*' }, Step)
    if ($problems.Count) {
        $head.Margin = '0,20,0,0'
        $about = New-UiText 'What the last run found, and what you can do about it. Click one for its log and a way to try it again. It goes away once a run finds it fixed.' 'Caption'
        $about.Margin = '0,2,0,8'
        [void]$body.Children.Add($about)
        $few = -not $Ui.AllProblems -and $problems.Count -gt 6
        $rows = New-UiRowCard @(foreach ($p in $(if ($few) { $problems | Select-Object -First 5 } else { $problems })) {
            $bad = "$($p.Status)" -like 'FAILED*'
            $note = "$($p.Note)"
            if ($note) { $note = $note.Substring(0, 1).ToUpper() + $note.Substring(1) }
            $advice = if ($Data.Advice) { $Data.Advice[$p.Step] }
            @{ Icon = $(if ($bad) { 0xEA39 } else { 0xE7BA }); Tone = $(if ($bad) { 'Bad' } else { 'Warning' }); Tag = $p.Step
               Title = $(if ($bad) { "$($p.Step): $("$($p.Status)" -creplace '^FAILED \(exit code -?\d+\)$', "didn't finish" -creplace '^FAILED', 'failed')" } else { $p.Step })
               Help = $(if ($bad) { "$(if ($note) { "$note. " })The next run tries it again. If it keeps failing, its log says why." } elseif ($advice) { $advice } elseif ($note) { $note } else { 'Finished with warnings; they are in its log.' }) }
        })
        foreach ($b in $rows.Buttons) { $b.ToolTip = "Open its log"; Add-UiHandler $b 'Click' { param($Source) Open-MenuLog (Get-UiRoot $Source) $Source.Tag } 'Menu' }
        [void]$body.Children.Add($rows.Root)
        if ($few) {
            $all = New-UiButton "Show all $($problems.Count)" 'LinkButton'
            $all.HorizontalAlignment = 'Left'; $all.Margin = '0,10,0,0'
            Add-UiHandler $all 'Click' { param($Source) $ui = Get-UiRoot $Source; $ui.AllProblems = $true; Set-MenuView $ui $ui.HomeData } 'Menu'
            [void]$body.Children.Add($all)
        }
    } else {
        $none = if ($d.LastRun) { @{ Icon = 0xEC61; Tone = 'Good'; Title = 'Nothing needs a look' } } else { @{ Icon = 0xE946; Tone = 'Text2'; Title = 'What the first run finds is listed here' } }
        [void]$body.Children.Add((New-UiRowCard @($none + @{ Static = $true })).Root)
    }

    # Two cards to a row, 8 between them.
    $grid = New-Object Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 2; $grid.Margin = '-4,8,-4,0'
    foreach ($drive in @($d.Drives | Where-Object { $_ })) { [void]$grid.Children.Add((New-MenuDriveCard $drive)) }
    $off = $Data.Scheduled -and "$($Data.Status)" -match 'Disabled'
    $next = if ($Data.NextRun -and -not $off) {
        $when = Format-When $Data.NextRun
        New-UiCard -Icon 0xE787 -Title "Next run $($when -replace '^on ', '')" -Help 'Change when in the settings' -Chevron
    } elseif ($off) { New-UiCard -Icon 0xE7BA -Title 'Scheduled runs are switched off' -Help "In Windows' Task Scheduler. Switch them off and on again under This tool" -Chevron
    } elseif ($Data.Scheduled) { New-UiCard -Icon 0xE787 -Title 'Runs are scheduled' -Help 'Change when in the settings' -Chevron }
    else { New-UiCard -Icon 0xE787 -Title 'No scheduled runs' -Help 'Switch them on to update by itself' -Chevron }
    $next.Root.Margin = '4'
    $next.Root.Tag = if (-not $off -and ($Data.Scheduled -or $Data.NextRun)) { 'settings' } else { 'This tool' }
    Add-UiHandler $next.Root 'Click' { param($Source) $ui = Get-UiRoot $Source; if ($Source.Tag -eq 'settings') { Invoke-MenuKey $ui 'settings' } else { Set-MenuPage $ui $Source.Tag } } 'Menu'
    [void]$grid.Children.Add($next.Root)
    [void]$body.Children.Add($grid)
}

# How a share of something is: its colour and its icon.
function Get-MenuTone([double]$Points, [double]$Of) {
    if ($Points -ge $Of) { @{ Tone = 'Good'; Icon = 0xEC61 } } elseif ($Points -ge $Of / 2) { @{ Tone = 'Warning'; Icon = 0xE7BA } } else { @{ Tone = 'Bad'; Icon = 0xEA39 } }
}

# The health score, and a bar per area: as wide as the points it's worth, and as full as the ones it got.
function New-MenuHealthCard($Ui, $Dashboard) {
    $h = if ($Dashboard.Health) { $Dashboard.Health } else { $Dashboard.Fresh }
    $card = ConvertFrom-UiXaml @'
<Border><StackPanel Margin="16,14">
  <DockPanel>
    <ContentControl x:Name="Link" DockPanel.Dock="Right" Focusable="False" VerticalAlignment="Center" Margin="16,0,0,0"/>
    <TextBlock x:Name="Score" FontSize="28" FontWeight="SemiBold" Margin="0,0,14,0" VerticalAlignment="Center" TextOptions.TextFormattingMode="Ideal"/>
    <StackPanel VerticalAlignment="Center"><TextBlock x:Name="Head" FontWeight="SemiBold" LineHeight="20"/><TextBlock x:Name="Why"/></StackPanel>
  </DockPanel>
  <Grid x:Name="Areas" Margin="-2,12,-2,0"/>
  <TextBlock x:Name="How" Margin="0,12,0,0"/>
</StackPanel></Border>
'@
    $card.Style = Get-UiStyle 'CardBorder'
    $card.FindName('Score').FontFamily = (Get-UiStyleSet)['TitleFont']
    $why = $card.FindName('Why'); $why.Style = Get-UiStyle 'Caption'
    $Ui.Score = $card.FindName('Score'); $Ui.HealthWhy = $why
    $areas = $card.FindName('Areas')
    $how = $card.FindName('How'); $how.Style = Get-UiStyle 'Caption'
    $how.Text = "How it's counted: an area loses points when its checks give warnings, and Space when $env:SystemDrive fills up. 100 means none did."
    if ($Dashboard.LastRun) {
        $link = New-UiButton 'Last report, in the browser' 'LinkButton'
        Connect-MenuEntry $Ui $link 'report'
        $card.FindName('Link').Content = $link
    }
    if (-not $h) {
        $card.FindName('Score').Text = '?'
        $card.FindName('Head').Text = 'PC health'
        $why.Text = 'Not known yet: it comes with the first run.'
        $areas.Visibility = 'Collapsed'; $how.Visibility = 'Collapsed'
        return $card
    }
    $card.FindName('Score').Text = "$($h.Score)"
    $card.FindName('Head').Text = 'PC health, out of 100'
    $parts = @($h.Parts | Where-Object { $_ })
    $lost = 100 - [int]$h.Score
    $reasons = @($parts | Where-Object { $_.Why } | ForEach-Object { $_.Why }) -join '; '
    $why.Text = $(if ($lost -and $reasons) { "$lost point$(if ($lost -ne 1) { 's' }) lost: $reasons." } elseif ($lost) { "$lost points lost." } else { 'No points lost.' }) +
                $(if (-not $Dashboard.LastRun) { ' The other areas come with the first run.' } elseif ($Dashboard.Health -and $h.When) { " Worked out $(Format-RunWhen $h.When)." })
    if ($Dashboard.LastRun -and @($Dashboard.NotChecked).Count -and $Dashboard.NotChecked) { $how.Text = "Not checked yet: $(@($Dashboard.NotChecked) -join ', '). Update everything checks them. $($how.Text)" }
    $looksAt = @{ Security = 'Virus protection and updates'; Drives = 'Drives, system files'; Crashes = 'How stable it runs'; Backups = 'Copies of your files'; Space = "Free space on $env:SystemDrive" }
    foreach ($a in $parts) {
        $tone = Get-MenuTone $a.Points $a.Of
        $column = New-Object Windows.Controls.ColumnDefinition
        $column.Width = New-Object Windows.GridLength ([math]::Max(1, [double]$a.Of)), 'Star'
        $areas.ColumnDefinitions.Add($column)
        $area = New-Object Windows.Controls.StackPanel
        [void]$area.Children.Add((New-UiMeter $a.Points $a.Of $tone.Tone 8))
        $name = New-Object Windows.Controls.StackPanel
        $name.Orientation = 'Horizontal'; $name.Margin = '0,8,0,0'
        $mark = New-UiText ([string][char]$tone.Icon) 'Icon' $tone.Tone
        $mark.FontSize = 12; $mark.Width = 18
        $word = New-UiText $a.Name 'Caption' 'Text'
        [void]$name.Children.Add($mark); [void]$name.Children.Add($word)
        [void]$area.Children.Add($name)
        foreach ($line in "$($looksAt[$a.Name])", "$($a.Points) of $($a.Of)") {
            $text = New-UiText $line 'Caption'
            $text.Margin = '0,0,4,0'
            [void]$area.Children.Add($text)
        }
        # An area that lost points opens the log of the step that took them (the space: Clean up).
        $step = if ("$($a.Why)" -match '^warnings from (.+)$') { ($Matches[1] -split ', ')[0] }
        if ($step -or ($a.Name -eq 'Space' -and $a.Why)) {
            $b = New-Object Windows.Controls.Button
            $b.Style = Get-UiStyle 'LinkButton'
            $b.HorizontalContentAlignment = 'Stretch'
            $do = New-UiText $(if ($step) { 'See why' } else { 'Clean up' }) 'Caption' 'Link'
            [void]$area.Children.Add($do)
            $b.Content = $area; $b.Tag = "$step"; $b.ToolTip = "$($a.Why.Substring(0, 1).ToUpper())$($a.Why.Substring(1)). $(if ($step) { 'Open the log' } else { 'Clean up' })"
            Add-UiHandler $b 'Click' { param($Source) $ui = Get-UiRoot $Source; if ($Source.Tag) { Open-MenuLog $ui $Source.Tag } else { Set-MenuPage $ui 'Clean up' } } 'Menu'
            $area = $b
        }
        $area.VerticalAlignment = 'Top'; $area.Margin = '2,0'
        [Windows.Automation.AutomationProperties]::SetName($area, "$($a.Name): $($a.Points) of $($a.Of) points")
        [Windows.Automation.AutomationProperties]::SetHelpText($area, "$($looksAt[$a.Name])")
        [Windows.Controls.Grid]::SetColumn($area, $areas.ColumnDefinitions.Count - 1)
        [void]$areas.Children.Add($area)
    }
    $card
}

# A drive's free space (Get-DiskSpace), with a mark when it's running out.
function New-MenuDriveCard($Drive) {
    $free = $Drive.FreeGB / [math]::Max(1, $Drive.SizeGB)
    $tone = if ($free -lt 0.1) { 'Bad' } elseif ($free -lt 0.2) { 'Warning' } else { 'Accent' }
    $card = New-Object Windows.Controls.Border
    $card.Style = Get-UiStyle 'CardBorder'; $card.Margin = '4'; $card.MinHeight = 64
    $all = New-Object Windows.Controls.StackPanel
    $all.Margin = '16,12'; $all.VerticalAlignment = 'Center'
    $line = New-Object Windows.Controls.DockPanel
    $space = New-UiText "$([math]::Round($Drive.FreeGB)) GB free of $([math]::Round($Drive.SizeGB)) GB" '' 'Text2'
    [Windows.Controls.DockPanel]::SetDock($space, 'Right')
    [void]$line.Children.Add($space)
    if ($tone -ne 'Accent') {
        $mark = New-UiText ([string][char]$(if ($tone -eq 'Bad') { 0xEA39 } else { 0xE7BA })) 'Icon' $tone
        $mark.FontSize = 14; $mark.Margin = '0,0,8,0'
        [void]$line.Children.Add($mark)
    }
    $name = New-UiText "$($Drive.Drive) $($Drive.Label)".Trim()
    $name.TextTrimming = 'CharacterEllipsis'; $name.Margin = '0,0,12,0'
    [void]$line.Children.Add($name)
    # Only when it's running out: the bar and the numbers say the rest.
    $share = New-UiText $(if ($tone -ne 'Accent') { "$([math]::Round(100 * $free))% free, $(if ($tone -eq 'Bad') { 'almost full' } else { 'running low' }). $(if ($Drive.Drive -like "$env:SystemDrive*") { 'Clean up can help.' } else { 'Biggest files, on Clean up, shows what fills it.' })" }) 'Caption'
    $share.Margin = '0,6,0,0'
    $bar = New-UiMeter ($Drive.SizeGB - $Drive.FreeGB) $Drive.SizeGB $tone
    $bar.Margin = '0,10,0,0'
    [Windows.Automation.AutomationProperties]::SetName($bar, "$($Drive.Drive) used")
    [void]$all.Children.Add($line); [void]$all.Children.Add($bar); [void]$all.Children.Add($share)
    $card.Child = $all
    $card
}

# The cleanup card's text, with how much space what it cleans takes up, and at the right how much it
# would free. Measured in the background (it takes a few seconds): when the menu opens, and again
# after each run ($Running: a run is going on now). Call it again to pick up the result.
function Update-MenuCleanup($Ui, [bool]$Running) {
    $c = $Ui.Cleanup
    if ($c.Job) {
        $sizes = Receive-CleanupSizes $c.Job
        if ($null -ne $sizes) { $c.Job = $null; $c.Total = Format-CleanupTotal $sizes; $c.Free = Format-Size ($sizes | Measure-Object Freeable -Sum).Sum }
    } elseif ($c.Due -and -not $Running) {
        $settings = Read-Settings (Join-Path $Ui.Root 'settings.psd1') (Get-LocalSettingsPath $Ui.Root)
        $c.Job = Start-CleanupSizes $settings
        $c.Due = $false
    }
    if ($Running) { $c.Due = $true }
    Show-MenuCleanup $Ui
}
function Show-MenuCleanup($Ui) {
    if (-not $Ui.Helps['cleanup']) { return }   # its page isn't made yet
    $c = $Ui.Cleanup
    $total = if ($c.Total) { $c.Total -replace '; the cleanup would free about .*$', '.' } else { 'Measuring how much space they take up...' }
    $Ui.Helps['cleanup'].Text = (Get-MenuItems $false $false $false $total | Where-Object { $_.Key -eq 'cleanup' }).Help
    $Ui.Facts['cleanup'].Text = if ($c.Free) { "Frees about $($c.Free)" } else { 'Measuring...' }
}

# Re-reads the status into the window ($Ui from New-MenuForm). -HomeOnly: just Home, before the window is drawn. The
# rest has to follow soon (Show-Menu does that, or Set-MenuPage when a page is opened before).
function Update-MenuForm($Ui, [switch]$HomeOnly) {
    if ($Ui.Leaving) { return }   # its last moment (Show-UiFarewell)
    $data = Get-MenuData $Ui -HomeOnly:$HomeOnly
    Set-MenuView $Ui $data
    if ($HomeOnly) { return }
    Update-MenuCleanup $Ui $data.Running
    Update-UiTheme $Ui
}

# Opens the log window at a step.
function Open-MenuLog($Ui, [string]$Step) {
    try { $message = Show-LogWindow $Step } catch { $message = "That didn't work: $_`n`nTry it once more. If it keeps happening, Check this setup (on the This tool page) may say why." }
    if ($message -and -not $Ui.Leaving) { [void](Show-Message @($Ui.Window, $message, 'Update Windows', 'OK', 'Information')) }
}

# Does what the menu entry $Key says (a click on it), and shows what came of it. Nothing while a question is open: that
# needs its answer first. $Pick: see Invoke-MenuItem. -AtPage: on the entry's own page, so that Back goes there.
function Invoke-MenuKey($Ui, [string]$Key, [hashtable]$Pick, [switch]$AtPage) {
    if ($Ui.Leaving -or (Test-UiAsking $Ui)) { return }
    # Something is open over the page: that goes first, and once its code has ended comes this. (Not before: it may still
    # ask something, or wait for work that it stops.)
    if ($Ui.View -or $Ui.Opening) {
        if (($Ui.View.Key -eq $Key -and -not $Pick) -or -not (Close-UiViews $Ui)) { return }
        Start-MenuKey $Ui $Key $Pick -AtPage:$AtPage
        return
    }
    $Ui.Opening = $Key
    try { Invoke-MenuEntry $Ui $Key $Pick -AtPage:$AtPage } finally { $Ui.Opening = $null; Start-MenuNext $Ui }
}

# Invoke-MenuKey in a moment: once the code that runs now has ended.
function Start-MenuKey($Ui, [string]$Key, [hashtable]$Pick, [switch]$AtPage) {
    $Ui.Next = @{ Key = $Key; Pick = $Pick; AtPage = [bool]$AtPage }
    Start-MenuNext $Ui
}
function Start-MenuNext($Ui) {
    if (-not $Ui.Next) { return }
    $go = ${function:Invoke-UiHandler}
    $do = {
        param($Source)
        $n = $Source.Next
        # While the entry before still asks or says something, this waits for its end (Invoke-MenuKey starts it again).
        if (-not $n -or $Source.Leaving -or ($Source.Opening -and -not $Source.View)) { return }
        $Source.Next = $null
        Invoke-MenuKey $Source $n.Key $n.Pick -AtPage:$n.AtPage
    }
    [void]$Ui.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ContextIdle, [Action]{ & $go $Ui $null $do 'Menu' }.GetNewClosure())
}

function Invoke-MenuEntry($Ui, [string]$Key, [hashtable]$Pick, [switch]$AtPage) {
    if ($Key -eq 'dashboard') { Set-MenuPage $Ui 'Home'; return }
    $scheduled = [bool](Get-UpdateTask)
    $desktop = Test-Shortcut 'Desktop'; $tray = Test-Shortcut 'Tray'
    $item = Get-MenuItems $scheduled $desktop $tray -Ready ([bool](Get-StandbyTask $Ui.Root)) | Where-Object { $_.Key -eq $Key }
    if ($AtPage -and $Key -ne 'settings' -and ($Ui.Page -ne $item.Page -or $Ui.Found.Visibility -eq 'Visible')) { $Ui.Search.Text = ''; Set-MenuPage $Ui $item.Page }
    if ($Key -eq 'schedule') { $Ui.Pending[$Key] = @{ On = -not $scheduled; Until = (Get-Date).AddSeconds(15) } }
    $ask = { param($Question) (Show-Message @($Ui.Window, $Question, 'Update Windows', 'YesNo', 'Warning') -Labels @{ Yes = $item.Yes }) -eq 'Yes' }
    $script:MenuCloses = $false   # set when a new version is being installed
    try { $message = Invoke-MenuItem $item $Ui.Root (Get-MenuTicks $Ui) $ask -InWindow -Pick $Pick }
    catch { $message = "That didn't work: $_`n`nTry it once more. If it keeps happening, Check this setup (on the This tool page) may say why." }
    if ($Ui.Leaving) { return }
    if ($Ui.Waits) { Show-UiViewPlace $Ui }   # nothing opened
    if ($script:MenuCloses) { $Ui.Window.Close(); return }
    if ($message) { [void](Show-Message @($Ui.Window, $message, 'Update Windows', 'OK', 'Information')) }
    if ($message) { $Ui.Pending.Remove($Key) }   # it wasn't done
    $Ui.Cache.Stamp = $null   # it may have changed what the pages say
    [void](Update-MenuSteps $Ui)
    Update-MenuForm $Ui
}

# ----- Only one main window -----
#
# The first main window of this copy holds a mutex for as long as it's there; Windows frees it also after a crash.
# Another start finds it taken: it writes what to open in update-logs\state\open-<process>.txt, sets an event the
# window looks at, and ends once the window has taken that file away. (Per copy: the names hold its data folder.)

# What may be asked for from outside: only entries that show a page. Any program can write such a file, and the window
# is administrator: never add one that starts, stops, removes or switches something, or runs a command. ("Update
# Windows.exe" asks too, with the same words: Request in launcher\Launcher.cs.)
$MenuPageKeys = 'settings', 'extra', 'unmanaged', 'unused', 'duplicates', 'biggest', 'olddrivers', 'startup', 'reports', 'compare', 'logs', 'undo', 'restore', 'reinstall'

# What a request asks for: @{ Key; Pick } for Invoke-MenuKey, or $null (only come to the front). $Text: one of
# $MenuPageKeys, or an update-windows: link.
function ConvertFrom-MenuRequest([string]$Text) {
    if ($MenuPageKeys -ccontains $Text) { return @{ Key = $Text } }
    $link = ConvertFrom-UpdateLink $Text
    if (-not $link) { return $null }
    if ($link.Action -eq 'undo') { return @{ Key = 'undo'; Pick = @{ Run = $link.Run; Name = $link.Name } } }
    @{ Key = $link.Action }
}

# (And per version: a window from before an update still runs the old one, and must not stand in for the new one. The
# version is kept from the first look, as an update changes the file under an open window.)
$script:MainWindowVersion = $null
function Get-MainWindowName([string]$What, [switch]$AnyVersion) {
    if (-not $script:MainWindowVersion) { $script:MainWindowVersion = Get-AppVersion }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$([IO.Path]::GetFullPath($Run.LogRoot).TrimEnd('\').ToLowerInvariant())|$(if (-not $AnyVersion) { $script:MainWindowVersion })")) } finally { $sha.Dispose() }
    "Local\UpdateWindows-$What-$([BitConverter]::ToString($hash, 0, 8) -replace '-')"
}
# Lets your other programs find and set what this window makes as administrator: "Update Windows.exe" isn't one.
function Get-MainWindowAccess([string]$For) {
    $access = New-Object "Security.AccessControl.${For}Security"
    foreach ($who in [Security.Principal.WindowsIdentity]::GetCurrent().User, (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544')) {
        $access.AddAccessRule((New-Object "Security.AccessControl.${For}AccessRule" $who, 'Modify, Synchronize, ReadPermissions', 'Allow'))
    }
    $access
}
function New-MainWindowSignal { New-Object Threading.EventWaitHandle $false, 'AutoReset', (Get-MainWindowName 'Open'), ([ref]$false), (Get-MainWindowAccess 'EventWaitHandle') }

# Makes this process the one with the main window, unless another is ($Wait: milliseconds to wait for that to end).
$script:MainWindowMutex = $null
function Enter-MainWindow([int]$Wait = 0) {
    if ($script:MainWindowMutex) { return $true }
    $mutex = New-Object Threading.Mutex $false, (Get-MainWindowName 'Main'), ([ref]$false), (Get-MainWindowAccess 'Mutex')
    try { $mine = $mutex.WaitOne($Wait) }
    catch { $mine = $_.Exception.InnerException -is [Threading.AbandonedMutexException] }   # the one before crashed: ours now
    if ($mine) { $script:MainWindowMutex = $mutex } else { $mutex.Dispose() }
    $mine
}
function Exit-MainWindow {
    if ($script:MainWindowMutex) { try { $script:MainWindowMutex.ReleaseMutex() } catch { }; $script:MainWindowMutex.Dispose(); $script:MainWindowMutex = $null }
}

# Has the main window that is open already show $What (ConvertFrom-MenuRequest). False: there is none, or it doesn't
# answer in 4 seconds (it hangs), so this process opens one. $Start: milliseconds to wait for one that is just starting.
function Send-MenuRequest([string]$What, [int]$Start = 15000, [int]$Answer = 4000) {
    $file = $null
    try {
        if (Enter-MainWindow) { return $false }
        $until = (Get-Date).AddMilliseconds($Start)
        while ((Get-Date) -lt $until) {
            if (-not $file) {
                # Its event is there once it's on the screen.
                $signal = $null
                if ([Threading.EventWaitHandle]::TryOpenExisting((Get-MainWindowName 'Open'), [ref]$signal)) {
                    $file = Join-Path $Run.LogRoot "state\open-$PID.txt"
                    New-Item -ItemType Directory -Force -Path (Split-Path $file) | Out-Null
                    [IO.File]::WriteAllText($file, $What)
                    # Windows lets only the program in use bring a window to the front: that right goes along.
                    Add-ThemeType
                    [void][UpdateWindows.DarkTheme]::AllowSetForegroundWindow(-1)
                    [void]$signal.Set(); $signal.Dispose()
                    $until = (Get-Date).AddMilliseconds($Answer)
                }
            } elseif (-not (Test-Path -LiteralPath $file)) { return $true }
            if (Enter-MainWindow 100) { return $false }   # it closed meanwhile
        }
        $false
    } catch { $false }
    finally { if ($file) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue } }
}

# The window's side, a few times a second: does what another start asked for.
function Receive-MenuRequest($Ui) {
    if ($Ui.Leaving) { return }   # the other one waits until this is gone
    [void](Enter-MainWindow)      # opened beside one that hung: it's the main one once that is gone
    if (-not $Ui.Signal.WaitOne(0)) { return }
    $what = Read-MenuRequest
    # Not while a message is open, or it's at work on something: then it only comes to the front.
    $handle = (New-Object Windows.Interop.WindowInteropHelper $Ui.Window).Handle
    $free = [UpdateWindows.DarkTheme]::IsWindowEnabled($handle) -and $Ui.Window.Content.IsEnabled -and -not ($Ui.Opening -and -not $Ui.View)
    if ("$($Ui.Window.WindowState)" -eq 'Minimized') { [void][UpdateWindows.DarkTheme]::ShowWindow($handle, 9) }   # SW_RESTORE
    [void][UpdateWindows.DarkTheme]::SetForegroundWindow([UpdateWindows.DarkTheme]::GetLastActivePopup($handle))
    if ($what -and $free) { Start-MenuKey $Ui $what.Key $what.Pick -AtPage }
}

# What the last request asks for (ConvertFrom-MenuRequest), and takes them all away.
function Read-MenuRequest {
    $files = @(Get-ChildItem -LiteralPath (Join-Path $Run.LogRoot 'state') -Filter 'open-*.txt' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
    $text = ''
    foreach ($f in $files) {
        # (One left by a program that was stopped is only cleared.)
        if ($f.Length -lt 4000 -and $f.LastWriteTime -gt (Get-Date).AddMinutes(-1)) { try { $text = [IO.File]::ReadAllText($f.FullName) } catch { } }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
    }
    ConvertFrom-MenuRequest $text
}

# ----- The window kept ready (the task: lib\Session.ps1) -----

# Ends the one that waits, of this copy in any version. (One that was opened is a window like any other by then.)
function Get-StandbyStopName { (Get-MainWindowName 'Stop' -AnyVersion) }
function Stop-StandbyWindow {
    $stop = $null
    try { if ([Threading.EventWaitHandle]::TryOpenExisting((Get-StandbyStopName), [ref]$stop)) { [void]$stop.Set(); $stop.Dispose() } } catch { }
}

# update.ps1 -Standby: loads the main window, and shows it once it's asked for.
function Show-StandbyWindow([string]$Root) {
    Add-Type -AssemblyName System.Windows.Forms
    if ((Test-FirstStart $Root) -or -not (Get-StandbyTask $Root)) { return }
    if (-not (Enter-MainWindow 5000)) { return }   # one is open: the next comes when that is closed
    try { Show-Menu $Root -Standby } finally { Exit-MainWindow }
}

# Waits, hidden and without taking processor time, until the window is asked for. False: it isn't needed any more.
function Wait-MenuRequest($Ui) {
    $stop = New-Object Threading.EventWaitHandle $false, 'AutoReset', (Get-StandbyStopName)
    try {
        # As far as it can be made without being seen.
        Initialize-MenuPage $Ui
        [void](New-Object Windows.Interop.WindowInteropHelper $Ui.Window).EnsureHandle()
        $size = New-Object Windows.Size $Ui.Window.Width, $Ui.Window.Height
        $Ui.Window.Content.Measure($size); $Ui.Window.Content.Arrange((New-Object Windows.Rect $size)); $Ui.Window.Content.UpdateLayout()
        [GC]::Collect()
        $Ui.Signal = New-MainWindowSignal
        $frame = New-Object Windows.Threading.DispatcherFrame
        $which = [int[]]@(-1)
        [UpdateWindows.Waiting]::Start([Threading.WaitHandle[]]@($Ui.Signal, $stop), $which, [Delegate]::CreateDelegate([Action[bool]], $frame, 'set_Continue'))
        [Windows.Threading.Dispatcher]::PushFrame($frame)
        $which[0] -eq 0
    } finally { $stop.Dispose() }
}

# ----- Restore points -----

# System Restore's restore points, newest first: Created, Description, Type. Needs admin rights (the
# menu has them).
function Get-RestorePoints {
    $types = @{ 0 = 'App installed'; 1 = 'App removed'; 10 = 'Driver installed'; 12 = 'Settings changed'; 13 = 'Cancelled' }
    @(Get-ComputerRestorePoint -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{
            Created     = [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime)
            Description = $_.Description
            Type        = $(if ($types.ContainsKey([int]$_.RestorePointType)) { $types[[int]$_.RestorePointType] } else { 'Other' })
        }
    } | Sort-Object Created -Descending)
}

# How much space restore points use on the Windows drive and may use: "1.2 GB of at most 5 GB", or
# $null when Windows doesn't say. (From vssadmin; its "(1%)" parts are left out.)
function Get-RestorePointSpace([string[]]$VssadminOutput = @(vssadmin list shadowstorage "/for=$env:SystemDrive" 2>$null)) {
    $used = $null; $max = $null
    foreach ($line in $VssadminOutput) {
        if ($line -match 'Used Shadow Copy Storage space:\s*(.+?)\s*(\(.*\))?\s*$') { $used = $Matches[1] }
        elseif ($line -match 'Maximum Shadow Copy Storage space:\s*(.+?)\s*(\(.*\))?\s*$') { $max = $Matches[1] }
    }
    if (-not $used) { return $null }
    "$used$(if ($max) { " of at most $max" })"
}

# The restore points window: a New-UiListWindow with OpenButton and CreateButton.
function New-RestorePointsForm($Points, [string]$Space) {
    $ui = New-UiListWindow -Title 'Restore points' -Columns @(
        @{ Title = 'Created'; Width = 210 }
        @{ Title = 'Made when'; Width = 170 }
        @{ Title = 'Description'; Width = '*' })
    $ui.Empty.Text = "No restore points.`nCreate one now makes the first, and turns System Restore on if it is off. Runs make one too."
    $ui.CreateButton = Add-UiBarButton $ui 'Create one now'
    $ui.OpenButton = Add-UiBarButton $ui 'Open System Restore'
    Set-RestorePointsView $ui $Points $Space
    $ui
}

# Fills the window ($Ui from New-RestorePointsForm) with the restore points, newest first.
function Set-RestorePointsView($Ui, $Points, [string]$Space) {
    $points = @($Points | Where-Object { $_ })
    $en = [Globalization.CultureInfo]::InvariantCulture
    $Ui.Summary.Text = if ($points.Count) { "$(Format-Count $points.Count 'restore point'); the newest is from $($points[0].Created.ToString('dddd d MMMM yyyy, HH:mm', $en))." }
    $Ui.Note.Text = "To go back to one, press Open System Restore and follow Windows' steps. The PC restarts; your own files stay, but apps and drivers installed since then are removed. Windows makes at most one point a day.$(if ($Space) { " They use $Space on $env:SystemDrive (the limit is in the settings, under Cleanup)." })"
    Set-UiRows $Ui @(foreach ($p in $points) { New-UiRow @($p.Created.ToString('d MMMM yyyy, HH:mm', $en), "$($p.Type)", "$($p.Description)") -Data $p -Sort @($p.Created) -Tip "$($p.Description)" })
}

# Makes a restore point now (turning System Restore on for the Windows drive, as the Restore point
# step does) and says how it went. Windows makes at most one a day and declines with a warning.
function New-RestorePointNow {
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description "Made by hand (Update Windows) $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -RestorePointType MODIFY_SETTINGS `
            -WarningVariable declined -WarningAction SilentlyContinue -ErrorAction Stop
    } catch { return "Couldn't make a restore point: $_" }
    if ($declined) { return 'Windows makes at most one restore point a day, and there is one from the last 24 hours already.' }
    'Made a restore point.'
}

# Before the menu changes something hard to undo (removing drivers, uninstalling, going back to an
# older version): a restore point, with RestorePointBeforeChanges. Windows makes at most one a day,
# so there may already be one from today's run instead. Returns what happened, for the log only.
function New-SafetyRestorePoint([string]$What) {
    if (-not $Run.Settings.RestorePointBeforeChanges) { return 'off' }
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description "Before $What (Update Windows)" -RestorePointType MODIFY_SETTINGS -WarningVariable declined -WarningAction SilentlyContinue -ErrorAction Stop
        if ($declined) { 'one from the last 24 hours already' } else { 'made' }
    } catch { "couldn't: $_" }
}

# The command that reinstalls Microsoft Gaming Services (Xbox app games, Game Pass): removing the
# package and installing it again from the Store is the usual fix when it keeps crashing.
# Nothing is removed before the Store has answered. -Install: only the installing.
function Get-GamingServicesRepairCommand([switch]$Install) {
    $lines = @("if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw 'winget is missing, so nothing was changed. Update App Installer in the Microsoft Store first.' }")
    if (-not $Install) {
        $lines += 'winget show --id 9MWPM2CQNLHN --source msstore --accept-source-agreements | Out-Null'
        $lines += "if (`$LASTEXITCODE) { throw 'The Microsoft Store does not answer now, so nothing was removed. Try again later.' }"
        $lines += 'Get-AppxPackage -AllUsers Microsoft.GamingServices | Remove-AppxPackage -AllUsers'
    }
    $lines += 'winget install --id 9MWPM2CQNLHN --source msstore --accept-package-agreements --accept-source-agreements'
    $lines -join "`n"
}

function Show-RestorePoints {
    try { $points = Get-RestorePoints }
    catch { [void](Show-Message @("Couldn't read the restore points: $_", 'Update Windows', 'OK', 'Warning')); return }
    $ui = New-RestorePointsForm $points (Get-RestorePointSpace)
    Add-UiHandler $ui.OpenButton 'Click' { Start-Process rstrui.exe } 'Restore points'
    Add-UiHandler $ui.CreateButton 'Click' {
        Set-UiBusy $ui $true
        try { $message = New-RestorePointNow } finally { Set-UiBusy $ui $false }
        try { Set-RestorePointsView $ui (Get-RestorePoints) (Get-RestorePointSpace) } catch { }
        [void](Show-Message @($ui, $message, 'Update Windows', 'OK', 'Information'))
    } 'Restore points'
    [void](Show-UiWindow $ui)
}

# What the menu shows when you point at a step to tick, from history.csv rows: step name ->
# when it last ran, how it went, its note, and how long it usually takes.
function Get-StepTips($History) {
    $tips = @{}
    $steps = @{}   # name -> its newest row, how many there are, and the minutes of the good ones
    foreach ($r in $History) {
        $name = [string]$r.Step; $s = $steps[$name]
        if (-not $s) { $s = $steps[$name] = @{ Last = $r; Count = 0; Ok = New-Object 'Collections.Generic.List[double]' } }
        $s.Count++
        if ([string]::CompareOrdinal($r.Run, $s.Last.Run) -ge 0) { $s.Last = $r }
        if ($r.Status -like 'OK*') { $m = $r.Minutes -as [double]; if ($null -ne $m) { $s.Ok.Add($m) } }
    }
    foreach ($name in $steps.Keys) {
        $s = $steps[$name]; $last = $s.Last
        $usual = if ($s.Ok.Count) { "usually $([math]::Round((Get-Median $s.Ok), 1)) min" } else { 'no successful run yet' }
        $tips[$name] = "Last run $($last.Run): $($last.Status)$(if ($last.Note) { " - $($last.Note)" })`n" +
                       "$($s.Ok.Count) of $($s.Count) runs OK; $usual."
    }
    $tips
}

# This PowerShell's console window (0: it has none).
function Get-ConsoleHandle {
    Add-ThemeType
    [UpdateWindows.DarkTheme]::GetConsoleWindow()
}
function Test-ConsoleVisible { try { $h = Get-ConsoleHandle; [UpdateWindows.DarkTheme]::IsWindowVisible($h) } catch { $false } }

# Hides (or shows again) it: an empty window behind the menu.
function Set-ConsoleVisible([bool]$Visible) {
    try {
        $h = Get-ConsoleHandle
        if ($h -ne [IntPtr]::Zero) { [void][UpdateWindows.DarkTheme]::ShowWindow($h, $(if ($Visible) { 5 } else { 0 })) }
    } catch { }
}

# Shows the menu until it's closed. $Page: the page it opens at. $Open: a menu entry that shows a page, to open at once,
# on the page it's on; $Pick: see Invoke-MenuItem. -Standby: only once it's asked for (Wait-MenuRequest).
function Show-Menu([string]$Root, [string]$Page = 'Home', [string]$Open, [hashtable]$Pick, [switch]$Standby) {
    Initialize-Ui
    [Windows.Forms.Application]::EnableVisualStyles()
    $ui = New-MenuForm $Root
    if ($Standby) {
        Add-ThemeType
        Set-MenuPage $ui 'Home'
        Update-MenuForm $ui -HomeOnly   # the rest, like the space that the cleanup would free, once someone looks
        if (-not (Wait-MenuRequest $ui)) { $ui.Signal.Dispose(); $ui.Leaving = $true; $ui.Window.Close(); return }
        $asks = Read-MenuRequest
        if ($asks.Key -ne 'dashboard') { $Open = $asks.Key; $Pick = $asks.Pick }
        Update-RunSettings $Root
        # The screen and Windows' theme may be others by now.
        $ui.Window.Width = [math]::Min($ui.Window.Width, [Windows.SystemParameters]::WorkArea.Width); $ui.Window.Height = [math]::Min($ui.Window.Height, [Windows.SystemParameters]::WorkArea.Height)
        Update-UiTheme $ui
    }
    if ($Open -and $Open -ne 'settings') { $Page = (Get-MenuItems $false | Where-Object { $_.Key -eq $Open }).Page }
    Set-MenuPage $ui $Page
    if ($Open) { Show-MenuWait $ui }
    # A run may start or finish meanwhile, from here or elsewhere: keep the status current. (The timers
    # carry $ui in their Tag: a window opened from the menu has a $ui of its own, which they'd see.)
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [timespan]::FromSeconds(5); $timer.Tag = $ui
    Add-UiHandler $timer 'Tick' { param($Source) Update-MenuForm $Source.Tag } 'Menu'
    # The space the cleanup would free shows up as soon as it's measured.
    $soon = New-Object Windows.Threading.DispatcherTimer
    $soon.Interval = [timespan]::FromSeconds(1); $soon.Tag = $ui
    Add-UiHandler $soon 'Tick' { param($Source) if ($Source.Tag.Cleanup.Job) { Update-MenuCleanup $Source.Tag $false } } 'Menu (cleanup size)'
    # Home first; the other pages, and measuring what the cleanup would free, once the window is drawn.
    $rest = New-Object Windows.Threading.DispatcherTimer 'ApplicationIdle'
    $rest.Tag = $ui
    Add-UiHandler $rest 'Tick' { param($Source) $Source.Stop(); if ($Source.Tag.HomeData.HomeOnly) { Update-MenuForm $Source.Tag } } 'Menu'
    $ui.Rest = $rest
    # What another start asks for (Send-MenuRequest), from when this is on the screen.
    $asked = New-Object Windows.Threading.DispatcherTimer
    $asked.Interval = [timespan]::FromMilliseconds(300); $asked.Tag = $ui
    Add-UiHandler $asked 'Tick' { param($Source) Receive-MenuRequest $Source.Tag } 'Menu (another start)'
    $ui.Asked = $asked
    $ui.First = @{ Key = $Open; Pick = $Pick }
    Add-UiHandler $ui.Window 'ContentRendered' {
        param($Source)
        $ui = $Source.Tag
        if ($ui.Leaving) { return }
        $ui.Rest.Start()
        if (-not $ui.Signal) { try { $ui.Signal = New-MainWindowSignal } catch { } }
        if ($ui.Signal) { $ui.Asked.Start() }
        $first = $ui.First; $ui.First = $null
        if ($first.Key) { Start-MenuKey $ui $first.Key $first.Pick -AtPage }
    } 'Menu'
    Update-MenuForm $ui -HomeOnly:($Page -eq 'Home' -or $Open)
    $timer.Start(); $soon.Start()
    # Shown again afterwards only if it was there: the tray icon's process has a hidden one.
    $console = Test-ConsoleVisible
    if ($console) { Set-ConsoleVisible $false }
    try { [void](Enter-MainWindow) } catch { }
    try { [void](Show-UiWindow $ui) } finally { $timer.Stop(); $soon.Stop(); $rest.Stop(); $asked.Stop(); if ($ui.Signal) { $ui.Signal.Dispose() }; Exit-MainWindow; if ($console) { Set-ConsoleVisible $true } }
    # The next one, unless a new version is being installed: that starts its own.
    if (-not $script:MenuCloses) {
        # Its mutex stays there (free) until the next one has it: "Update Windows.exe" then waits for that one.
        $place = New-Object Threading.Mutex $false, (Get-MainWindowName 'Main'), ([ref]$false), (Get-MainWindowAccess 'Mutex')
        try { if (Start-StandbyWindow $Root) { Start-Sleep -Seconds 5 } } finally { $place.Dispose() }
    }
}
