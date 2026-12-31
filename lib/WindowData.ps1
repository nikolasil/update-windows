# What the windows of "Update Windows.exe" (launcher\) list, look up and change. Nothing here shows a window.

# ----- Opening them (update.ps1 -Menu, -Settings, -Window, -Link and -MorningSummary) -----

# Whether this "Update Windows.exe" has the windows in it. (Loaded from its bytes: it may be replaced.)
function Test-WindowProgram([string]$Path) {
    try { [bool][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($Path)).GetType('UpdateWindowsApp.WindowStart') } catch { $false }
}

# Has "Update Windows.exe" show a window, and doesn't wait for it: shortcuts, links and scheduled tasks of older versions
# come this way. A git copy's program is built first if need be. $Options: update.ps1's.
function Start-AppWindow([string]$Root, [hashtable]$Options) {
    $all = @(if ($Options.Window) { '-Window', $Options.Window } elseif ($Options.Link) { '-Link', $Options.Link } elseif ($Options.MorningSummary) { '-MorningSummary' } elseif ($Options.EditSettings) { '-Settings' } else { '-Menu' })
    if ($Options.Window -eq 'Run') {
        if ($Options.Check) { $all += '-Check' }
        foreach ($k in 'Only', 'Skip') { if ($Options[$k]) { $all += "-$k", ((Split-StepPatterns $Options[$k]) -join ',').TrimEnd('\') } }
    }
    $exe = Join-Path $Root $LauncherName
    try {
        $problem = $null
        try { Update-Launcher $Root } catch { $problem = $_ }   # the one there does it too, if it has the windows
        if (-not (Test-Installed $Root) -and -not (Test-WindowProgram $exe)) {
            if ($problem) { throw $problem }
            Update-Launcher $Root -Force
            if (-not (Test-WindowProgram $exe)) { throw "$exe is an older version than the files beside it. Delete it, then try again." }
        }
        $env:UPDATE_WINDOWS_STARTED = 1   # the program takes this away: it isn't to come back here
        Start-Process $exe -ArgumentList (ConvertTo-OptionText $all) -WorkingDirectory $Root -ErrorAction Stop
    } catch { [void](Show-Message @("Update Windows can't open its window.`n`n$_", 'Update Windows', 'OK', 'Warning')) }
    finally { $env:UPDATE_WINDOWS_STARTED = $null }
}

# ----- The main window -----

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

# What there is to tick on the Update page: @{ Groups (Name; About; Steps: Name, Help); Problems; Disabled; MinFree }, the
# last two for the health score.
function Get-MenuSteps([string]$Root) {
    Update-RunSettings $Root
    $all = @(Get-AllSteps $Root)
    $groups = @(foreach ($g in Get-StepGroups $all) {
        $steps = @(foreach ($name in $g.Steps) {
            $d = @($all | Where-Object { $_.Name -eq $name })[0]
            @{ Name = $name; Help = if ($d.Help) { "$($d.Help)" } else { Get-StepHelp $name "$($d.File)" "$($d.Own)" } }
        })
        @{ Name = $g.Name; About = $g.About; Steps = $steps }
    })
    @{ Groups = $groups; Problems = @($Run.StepProblems | Where-Object { $_ }); Disabled = @($Run.Settings.DisabledSteps); MinFree = [int]$Run.Settings.MinFreeSpaceGB }
}

# Measures in the background what the cleanup would free, and gives what is set when that's done; then Receive-MenuCleanup
# gives it in words: @{ Total; Free }.
function Start-MenuCleanup([string]$Root) {
    Update-RunSettings $Root
    $Run.Cleanup = Start-CleanupSizes $Run.Settings
    $Run.Cleanup.Handle.AsyncWaitHandle
}
function Receive-MenuCleanup {
    $sizes = Receive-CleanupSizes $Run.Cleanup
    if ($null -eq $sizes) { return }
    $Run.Cleanup = $null
    @{ Total = (Format-CleanupTotal $sizes) -replace '; the cleanup would free about .*$', '.'; Free = Format-Size ($sizes | Measure-Object Freeable -Sum).Sum }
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

# Changes when the steps may have: the settings (ExtraSteps) or the files in my-steps.
function Get-StepStamp([string]$Root) {
    $files = @(Get-Item -LiteralPath (Get-LocalSettingsPath $Root) -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath (Join-Path $Root $OwnStepsName) -Filter '*.ps1' -File -ErrorAction SilentlyContinue)
    ($files | ForEach-Object { "$($_.Name) $($_.LastWriteTimeUtc.Ticks)" }) -join '|'
}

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

# ----- Its pages -----

# A date in a table: '14 August 2026'; what isn't a date stays as it is.
function Format-ListDate($Date) {
    if (-not $Date) { return '' }
    $en = [Globalization.CultureInfo]::InvariantCulture
    try { ([datetime]$Date).ToString('d MMMM yyyy', $en) } catch { "$Date" }
}

# When a run was, in words: 'on 4 December at 03:00'.
function Format-RunDate($Run) { try { Format-When ([datetime]$Run) } catch { "on $Run" } }

# The Bytes of the items together.
function Get-TotalBytes($Items) {
    $sum = 0.0
    foreach ($i in @($Items)) { if ($i) { $sum += [double]$i.Bytes } }
    $sum
}

# Saves what a window lists ($Save does it): '' when that worked, else a sentence that says it didn't.
# The window shows the new list first, so it's right even when this fails.
function Save-WindowList([scriptblock]$Save) {
    $ErrorActionPreference = 'Stop'
    try { [void](& $Save); '' } catch { "Couldn't save the changed list, so it may show them again next time: $($_.Exception.Message)" }
}

# The unused apps state (Read-UnusedAppsState) without the apps named in $Names.
function Remove-AppsFromUnusedState([hashtable]$State, [string[]]$Names) {
    $copy = @{}
    foreach ($k in $State.Keys) { $copy[$k] = $State[$k] }
    $copy.Apps = @($State.Apps | Where-Object { $Names -notcontains $_.Name })
    $copy
}

# The unused apps state without the apps uninstalled since (their registry key is gone).
function Select-StillInstalledApps([hashtable]$State) {
    $gone = @($State.Apps | Where-Object { $_.Key -and -not (Test-Path -LiteralPath $_.Key) } | ForEach-Object Name)
    if ($gone.Count) { Remove-AppsFromUnusedState $State $gone } else { $State }
}

# Whether an uninstaller that has closed ($Id: its process) goes on in a copy of itself: one it started is there, and so is
# the app still.
function Test-UninstallGoesOn($App, [int]$Id) {
    [bool]((Get-CurrentUninstall $App) -and @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$Id" -ErrorAction SilentlyContinue).Count)
}

# Every HTML page in the logs folder, newest first in each group: @{ Path; Group; Title; Result; Sort }.
# $History: history.csv rows, for how each run went. A page of a kind not known here is listed too.
function Get-ReportPages([string]$LogRoot, $History) {
    $en = [Globalization.CultureInfo]::InvariantCulture
    $byRun = @{}
    foreach ($r in @($History)) { if ($r) { if (-not $byRun["$($r.Run)"]) { $byRun["$($r.Run)"] = New-Object Collections.ArrayList }; [void]$byRun["$($r.Run)"].Add($r) } }
    $order = 'Overview', 'Months', 'Runs', 'Others'
    $root = (Get-Item -LiteralPath $LogRoot -ErrorAction SilentlyContinue).FullName
    if (-not $root) { return }
    $pages = foreach ($f in Get-ChildItem -LiteralPath $root -Recurse -Filter '*.html' -File -ErrorAction SilentlyContinue) {
        $rel = $f.FullName.Substring($root.Length).TrimStart('\')
        $page = @{ Path = $f.FullName; Group = 'Others'; Title = $rel; Result = ''; Sort = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
        if ($rel -eq 'History.html') { $page.Group = 'Overview'; $page.Title = 'History'; $page.Result = 'Every run, with charts' }
        elseif ($rel -eq 'Compare.html') { $page.Group = 'Overview'; $page.Title = 'The last comparison of two runs'; $page.Result = "Made $(Format-When $f.LastWriteTime)" }
        elseif ($rel -match '^Monthly\\(\d{4}-\d\d)\.html$') {
            $page.Group = 'Months'; $page.Sort = $Matches[1]
            $page.Title = [datetime]::ParseExact($Matches[1], 'yyyy-MM', $en).ToString('MMMM yyyy', $en); $page.Result = 'All its runs together'
        } elseif ($rel -match '^Report\\.*?(\d{4}-\d\d-\d\d)_(\d\d)(\d\d)\d*\.html$') {
            $page.Group = 'Runs'; $page.Sort = "$($Matches[1]) $($Matches[2]):$($Matches[3])"
            $page.Title = "$(Format-ListDate $Matches[1]), $($page.Sort.Substring(11))"
            $steps = @($byRun[$page.Sort] | Where-Object { $_ })
            $failed = @($steps | Where-Object { "$($_.Status)" -like 'FAILED*' }).Count
            $warned = @($steps | Where-Object { "$($_.Status)" -like '*warnings*' }).Count
            $page.Result = if (-not $steps.Count) { '' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'All OK' }
        }
        [pscustomobject]$page
    }
    foreach ($g in $order) { $pages | Where-Object { $_.Group -eq $g } | Sort-Object Sort -Descending }
}

# Where a startup app is set, in words (Get-StartupApps' Where).
function Format-StartupWhere([string]$Where) {
    $who = if ($Where -like '*all users*') { 'Everyone' } elseif ($Where -like '*(you)*') { 'Only you' } else { return $Where }
    if ($Where -like 'Startup folder*') { "$who (Startup folder)" } else { $who }
}

# A list's name with what's in it ($Source from Get-ReinstallCommands).
function Format-ListSource([string]$Source) {
    switch -Regex ($Source) {
        '^winget$'     { 'Apps (winget)' }
        '^Chocolatey$' { 'Apps (Chocolatey)' }
        '^npm$'        { 'Node.js tools (npm)' }
        '^pip \((.+)\)$' { "$($Matches[1]) packages (pip)" }
        default        { $Source }
    }
}

# Where in Windows to do something about what a step warns of: @(button, address).
$StepFixes = @{
    'Backups'                 = 'Open backup settings', 'ms-settings:backup'
    'Security status'         = 'Open Windows Security', 'windowsdefender:'
    'Microsoft Store apps'    = "Open the Store's updates", 'ms-windows-store://downloadsandupdates'
    'Store apps, second look' = "Open the Store's updates", 'ms-windows-store://downloadsandupdates'
    'Optional updates'        = 'Open Windows Update', 'ms-settings:windowsupdate-optionalupdates'
}

# The kind of device in words (Windows' own names of driver classes); others as they are.
function Format-DriverClass([string]$Class) {
    $words = @{ Display = 'Graphics'; Net = 'Network'; MEDIA = 'Sound'; HIDClass = 'Input'; USB = 'USB'; System = 'Motherboard' }
    if ($words[$Class]) { $words[$Class] } else { $Class }
}

# The first ticked copy of each file that would have no copy left on disk: none of its unticked ones exist.
function Select-GroupsWithoutCopy($Groups, [string[]]$Ticked) {
    @(foreach ($g in @($Groups)) {
        $going = @($g.Paths | Where-Object { @($Ticked) -contains $_ })
        if (-not $going.Count) { continue }
        if (-not @($g.Paths | Where-Object { @($Ticked) -notcontains $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) }).Count) { $going[0] }
    })
}

# What the dashboard shows: Health (the saved score, or $null), Fresh (a score worked out now from
# the history and today's free space), LastRun ('yyyy-MM-dd HH:mm' or $null), LastResult ("all
# OK", "2 with warnings", ...), Problems (@{ Step; Status; Note } of steps whose last result wasn't OK),
# Drives (Get-DiskSpace), NotChecked (Get-UncheckedAreas).
function Get-DashboardData([string]$LogRoot, $History, $Drives, [hashtable]$Settings) {
    $mine = @(Get-LastRunRows $History)
    $last = if ($mine.Count) { $mine[0].Run }
    $failed = 0; $warned = 0
    foreach ($r in $mine) { if ("$($r.Status)" -like 'FAILED*') { $failed++ }; if ("$($r.Status)" -like '*warnings*') { $warned++ } }
    $newest = Get-NewestStepRows $History
    $latest = Get-LatestStatuses $newest.Values
    @{
        Health     = Get-SavedHealthScore $LogRoot
        Fresh      = Get-HealthScore $latest @($Drives) $Settings
        LastRun    = $last
        LastResult = if (-not $last) { 'no runs yet' } elseif ($failed) { "$failed failed$(if ($warned) { ", $warned with warnings" })" } elseif ($warned) { "$warned with warnings" } else { 'all OK' }
        Problems   = @(foreach ($step in @($latest.Keys | Sort-Object)) {
                         if ($latest[$step] -ne 'OK') { [pscustomobject]@{ Step = $step; Status = $latest[$step]; Note = "$($newest[$step].Note)" } } })
        Drives     = @($Drives)
        NotChecked = @(Get-UncheckedAreas $latest $Settings)
    }
}

# ----- The settings -----

# How a setting looks on its card: icon, title, unit (numbers) and help: what it does, what the value
# means, and what 0 or off does. (The comments in settings.psd1 say the same for people who edit the
# file.) All of it is optional: a setting that isn't here gets its name in words and its comment.
$SettingCards = @{
    ScheduleDays              = 0xE787, 'Days', '', 'The days updates run by themselves. If the PC was off, they run as soon as possible afterwards.'
    ScheduleTime              = 0xE823, 'Time', '', 'You have to be signed in (a locked PC is fine), and a laptop has to be plugged in.'
    ScheduleWakePC            = 0xE7E8, 'Wake the PC', '', 'Wake the PC from sleep for the scheduled run. Off: a run missed in sleep starts once the PC is awake.'
    WaitWhileInUse            = 0xE7F4, 'Wait while the PC is in use', '', 'A scheduled run waits while you use the keyboard or mouse (the last 10 minutes), a full-screen app, a game, the microphone or the camera.'
    WaitWhileInUseMinutes     = 0xE916, 'Wait at most', 'minutes', "After this long, the scheduled run starts even if you're using the PC. 0 = don't wait."
    MorningSummary            = 0xE706, 'Morning summary', '', 'When a scheduled run finished while you were away, show its results the next time you use the PC. "Something changed" means updates or problems.'
    QuietHours                = 0xE708, 'Quiet hours', '', "Scheduled runs don't notify you of their results between these times, on the PC or your phone. You see them when you're back, unless Morning summary is Never."

    RestartWhenNeeded         = 0xE777, 'When updates need a restart', '', '"Ask at the end" only asks after runs you start; scheduled runs just say so. "Restart by itself" waits for the delay below first: save your work.'
    RestartDelayMinutes       = 0xE916, 'Delay before restarting', 'minutes', 'Only for "Restart by itself": the time you have to save your work. At least 1 minute.'

    MinFreeSpaceGB            = 0xEDA2, 'Free space needed on C:', 'GB', 'The run is cancelled when C: has less free than this. 0 = never cancel for space.'
    RequireACPower            = 0xE83E, 'Only when plugged in', '', 'Laptops: On cancels every run on battery. Off cancels only below the battery level further down.'
    LightRunOnBattery         = 0xE945, 'Lighter run on battery', '', 'Laptops on battery: leave out the heavy checks (Defender scan, duplicate files, system file check) until a run on the charger.'
    RestorePointBeforeChanges = 0xE81C, 'Restore point before changes', '', 'Before the menu removes drivers, uninstalls an app, goes back to an older version or repairs Gaming Services, so you can undo it with System Restore. Windows makes at most one a day.'
    MinBatteryPercent         = 0xE83F, 'Battery needed', '%', 'Laptops on battery: the run is cancelled below this level. 0 = never. Not used when "Only when plugged in" is on.'
    AllowMeteredConnection    = 0xE701, 'Run on a metered connection', '', 'One where data is limited, like a phone hotspot. Updates can download several GB. Off: the run is cancelled.'
    CancelIfRestartPending    = 0xE777, 'Cancel when a restart is waiting', '', 'On: no run until you restart to finish earlier updates. Off: it warns and runs anyway.'

    DisabledSteps             = 0xE8FD, 'Steps to never run', '', 'A run goes through these steps one by one. Tick the ones to leave out of every run.'
    ExtraSteps                = 0xE710, 'Extra steps', '', 'Names of the extra steps that are switched on. Easier: the Update page, Extra steps, shows the ones for what this PC has, each with a switch.'
    WindowsUpdateSkipDrivers  = 0xE950, 'Leave out driver updates', '', 'Windows Update then installs no drivers. Useful when it keeps offering an old graphics driver.'
    WindowsUpdateSkipKBs      = 0xE711, 'Leave out particular updates', '', "Windows Update skips these. Use the number in the update's name, e.g. KB5034441."
    DriverBackupsToKeep       = 0xE74E, 'Driver backups to keep', '', 'The installed drivers are copied before Windows Update, when they changed since the last backup. 0 = no backups.'
    DriverBackupsMaxGB        = 0xEDA2, 'Space for driver backups', 'GB', 'Over this, the oldest are deleted; the newest is always kept. 0 = no limit.'
    DriverBackupsCompress     = 0xF012, 'Zip the driver backups', '', 'About half the size. You unzip one before putting its drivers back.'
    DriverBackupsSkipGraphics = 0xE7F4, 'Leave graphics drivers out of the backups', '', "They're often most of the size, and easy to download again from the maker."
    RemoveOldDrivers          = 0xE74D, 'Remove old driver versions', '', 'Windows keeps old drivers after installing newer ones. On: each run removes them for good, except the two newest of each. Off: it only lists them, and "Old driver versions" in the menu removes the ones you pick.'
    WingetExclude             = 0xE718, 'winget apps to leave alone', '', 'winget is Windows'' own app installer, and it updates most of your apps. The apps with these IDs keep their version, e.g. Microsoft.VisualStudio.2022.Community. The log of the step "winget apps" shows the ID of each app it updated, in brackets.'
    CheckInstallerSigners     = 0xEA18, 'Check who signed new installers', '', "A safety check before a winget app updates: if its installer isn't signed by the same company as last time, the update waits one run, with a warning. Each installer is downloaded twice for this."
    WingetFailStreak          = 0xE7BA, 'Warn after failed updates', 'runs', 'When a winget app failed to update this many runs in a row, say so and what to do. 0 = never.'
    KeepPackages              = 0xE718, 'Packages to keep on their version', '', 'Like "winget apps to leave alone", but for any kind: also npm, pip, Chocolatey and PowerShell packages and VS Code extensions, e.g. typescript. "Go back to an older version" can add to it.'
    UpdateBrowsers            = 0xE774, 'Update Chrome and Edge', '', "When one is out of date, start its own updater in the background. The new version is there once you restart the browser. Off: only say it's out of date."
    UpgradeAllPipPackages     = 0xE7B8, 'Update all Python packages', '', "Every outdated package installed with pip (Python's installer), for each Python on this PC. Off: only pip itself."
    DockerPruneAll            = 0xE7BA, 'Docker: also remove stopped containers', '', 'And unused networks. Data saved inside a stopped container is lost for good; data in volumes stays. Off: only unused leftovers (untagged images, build cache).'
    UpgradeNodeToLts          = 0xE74A, 'Move Node.js to the newest LTS', '', 'LTS is the version meant for everyday use, supported for years. Off: stay on the major version you have, with its smaller updates.'
    SelfUpdate                = 0xE896, 'Newer versions of this tool', '', "Looks on GitHub at each run. A newer version is downloaded, checked and put in place when the run is over; your settings and reports stay. A copy made with git isn't touched if you changed its files."

    TempFileAgeDays           = 0xE7C3, 'Temp files older than', 'days', '"Disk cleanup" deletes temp files, Windows Update downloads and crash reports older than this. 0 = all that aren''t in use.'
    RecycleBinAgeDays         = 0xE74D, 'Recycle Bin items older than', 'days', '"Disk cleanup" deletes items you threw away longer ago than this, for good. 0 = leave the Recycle Bin alone.'
    ClearPackageCaches        = 0xE7B8, 'Clear package caches', '', "Installers that pip, npm, Yarn, Chocolatey and NuGet kept after using them. They're downloaded again if needed."
    RestorePointMaxGB         = 0xE81C, 'Space for System Restore', 'GB', "Each run makes a restore point to go back to. This is the most they may use on C:; when it's full, Windows deletes the oldest. A PC that already allows more than 5 keeps that until you choose another number here. 0 = no restore point at each run."

    SystemFileCheckEveryDays  = 0xE9D9, 'System file check every', 'days', 'Finds damaged Windows files and repairs them. Takes 10-30 minutes. 0 = never.'
    MaxDaysWithoutRestart     = 0xE777, 'Warn without a restart for', 'days', "When Windows hasn't restarted for this long. 0 = don't check."
    LargeFolderReportBelowGB  = 0xE8B7, 'List the biggest folders below', 'GB', 'When C: has less than this free, the report lists its biggest folders. 0 = never.'
    TrackFolderGrowth         = 0xE8B7, 'Track how folders grow', '', 'Measure the folders on every drive at each run (a minute or two), and list the ones that grew. It then also says where lost free space went.'
    FolderGrowthMinGB         = 0xE8B7, 'Folder growth to list', 'GB', 'With the tracking above: list folders that grew by at least this since the last run.'
    DiskDropWarnGB            = 0xEDA2, 'Warn when free space drops by', 'GB', "On any drive, since the last run. 0 = don't check."
    DiskForecastDays          = 0xE9D2, 'Warn when a drive fills up within', 'days', 'Worked out from the last 30 days. "Full" is when less is free than a run needs (Checks before the run). 0 = don''t check.'
    UnusedAppDays             = 0xE71D, 'Apps not used for', 'days', 'List apps that Windows hasn''t started for this long, biggest first. "Unused apps" in the menu can uninstall them. 0 = don''t check.'
    UnusedAppsIgnore          = 0xE71D, 'Unused apps to leave out', '', 'Apps never to list as unused: names or parts of them, e.g. 7-Zip. "Unused apps" in the menu can add to it.'
    DownloadsOldDays          = 0xE896, 'Old downloads after', 'days', "List big files (100 MB or more) in Downloads not changed for this long, and installers of apps you already have. Deletes nothing. 0 = don't check."
    DuplicateFilesEveryDays   = 0xE8C8, 'Look for duplicate files every', 'days', 'Files of 100 MB or more stored more than once. Deletes nothing: "Duplicate files" in the menu shows them. 0 = never.'
    BackupMaxAgeDays          = 0xE753, 'Backups: system image no older than', 'days', "Warn when nothing backs up your documents: no OneDrive folder backup, no File History and no system image (a copy of the whole PC) this recent. 0 = don't check."
    ListOptionalUpdates       = 0xE895, 'List optional updates', '', 'Updates Windows Update has but only installs when you ask, such as some drivers and previews.'
    DefenderScanEveryDays     = 0xE83D, 'Defender quick scan every', 'days', "Windows' own virus scan. Left out when you use another antivirus. 0 = never."
    CheckTasksAndServices     = 0xE713, 'New scheduled tasks and services', '', 'Programs that apps set to run in the background. New ones since the last run are listed, with a warning if the program has no valid signature.'
    CheckHostsAndDns          = 0xE774, 'Hosts file, DNS and proxy', '', "These decide where your internet traffic goes, and malware may change them. Warns when the hosts file or proxy changed, or a DNS server became one it doesn't know."
    CheckWindowsFeatures      = 0xE782, 'Windows features', '', "List optional parts of Windows that are on but most PCs don't need. Changes nothing."
    LeftoversMinMB            = 0xE74D, 'Leftovers of uninstalled apps', 'MB', 'List folders of at least this size that uninstalled apps left behind. Deletes nothing. Needs "Save lists of installed apps". 0 = don''t look.'
    CheckBrowserExtensions    = 0xEA86, 'Browser extensions', '', 'List the extensions in Chrome, Edge, Brave and Firefox, and warn about new ones.'
    CheckNetwork              = 0xE701, 'Network', '', 'Cable speed, Wi-Fi signal and lost connections, and how fast the router and the internet answer.'
    CheckTemperatures         = 0xE9CA, 'Temperatures', '', 'How hot the drives and the PC are, if it reports that, and whether heat slowed the processor down.'
    CheckSleepWake            = 0xE708, 'Sleep and waking up', '', 'What woke the PC up, what can wake it, and what keeps it from sleeping.'
    CertificateWarnDays       = 0xEB95, 'Certificates and password that expire within', 'days', "Warn before your Windows password or a certificate (a digital ID, e.g. for work or VPN) expires. 0 = don't check either."
    GraphicsDriverMaxAgeDays  = 0xE7F4, 'Graphics driver older than', 'days', "Warn, and say where to get a new one. 0 = don't check."
    BiosMaxAgeDays            = 0xE950, 'BIOS older than', 'days', "The motherboard's built-in software. Warn, and say where to look for a newer one. 0 = don't check."
    BoardDriverMaxAgeDays     = 0xE950, 'Motherboard drivers older than', 'days', "Chipset, network and sound. Warn, with the maker's download page. 0 = don't check."
    StoreWaitWarnDays         = 0xE719, 'Store apps waiting for', 'days', 'Warn when a Microsoft Store app has had an update waiting this long. 0 = never.'

    StepTimeoutMinutes        = 0xE916, 'Limit for a step', 'minutes', "A step that runs longer is stopped, and the run goes on. Some have their own limit (Windows Update and winget apps 180, Disk cleanup 90)."
    StepTimeouts              = 0xE8FD, 'Your own limits for particular steps', '', "Used instead of the limit above and of a step's own limit."
    RetryOnNetworkError       = 0xE72C, 'Try again after a network problem', '', 'A step that fails because of the connection is tried once more, unless it failed the same way in its last 3 runs.'
    NetworkRetryDelaySeconds  = 0xE916, 'Wait before trying again', 'seconds', 'Gives the network time to recover. 0 = try again at once.'
    ParallelChecks            = 0xE8A9, 'Checks at the same time', '', 'Checks that change nothing can run side by side, which makes a run shorter. 0 or 1 = one after another.'

    LogRetentionMonths        = 0xE81C, 'Keep logs for', 'months', 'Older logs, reports, app lists and run history are deleted. 0 = keep only this month.'
    CompressLogsAfterMonths   = 0xF012, 'Zip logs after', 'months', 'Saves about nine tenths of the space, but "Step logs" in the menu no longer shows those months. 0 = never zip.'
    SaveAppLists              = 0xE8FD, 'Save lists of installed apps', '', 'Before and after each run. Off: reports can''t say what changed, and "Go back to an older version" and "Install apps from a run''s lists" get nothing new.'
    Notifications             = 0xEA8F, 'Windows notification', '', 'When a run finishes; click it for the report. Off also stops the weekly summary on the PC, but not the health score warning.'
    WriteEventLog             = 0xE7C3, 'Windows Event Log', '', "Also write each run's result to Windows' own log, for tools that read it (Application log, source UpdateWindows: 1000 OK, 1001 warnings, 1002 a step failed, 1003 cancelled)."
    PushNotifyUrl             = 0xE8EA, 'Push notifications to your phone', '', "The address of one of these services. Empty = none. Keep it private: anyone who has it can send to it.`nntfy (a free app): https://ntfy.sh/<a long random topic name>, then subscribe to that topic in the app`nDiscord: a channel webhook URL`nSlack: an incoming webhook URL`nTelegram: https://api.telegram.org/bot<token>/sendMessage?chat_id=<your chat id>"
    PushNotifyWhen            = 0xE8BD, 'When to send a push notification', '', "For a run's results. A problem is a step that failed or a run that was cancelled. Results of a scheduled run that ends in the quiet hours are not sent: change those, or the schedule, to get them. The weekly summary is always sent."
    WeeklyDigest              = 0xE787, 'Weekly summary', '', 'Runs, updated apps, free space, crashes and startup time of the past week, after the first run on or after this day. On the PC (not in quiet hours), and on your phone when an address is set.'
    HealthDropAlert           = 0xE95E, 'Warn when the health score drops by', 'points', "The score (0-100) says how the PC is doing. When it falls this much since the last run, you're told why, on the PC and on your phone when an address is set (not in quiet hours). 0 = never."

    SuggestNewSteps           = 0xEA80, 'Suggest extra steps', '', 'When this PC has a tool that an extra step could update too (e.g. Scoop), the notification and the report say so. Nothing is switched on by itself: that is up to you, on the Update page under Extra steps.'
    IgnoredSuggestions        = 0xE711, "Suggestions you don't want", '', 'Names of tools, or parts of them, e.g. Azure CLI.'
}

# What the choices are called (else the word itself).
$SettingChoiceTexts = @{
    RestartWhenNeeded = @{ never = 'Just say so'; ask = 'Ask at the end'; auto = 'Restart by itself' }
    PushNotifyWhen    = @{ problems = 'When there is a problem'; always = 'Always'; never = 'Never' }
    MorningSummary    = @{ changes = 'When something changed'; always = 'Always'; never = 'Never' }
    WeeklyDigest      = @{ never = 'Never' }
    SelfUpdate        = @{ pull = 'Get them at each run'; tell = 'Only say there is one'; never = "Don't check" }
}

# "MinFreeSpaceGB" -> "Min free space GB"
function Get-SettingLabel([string]$Name) {
    $words = [regex]::Matches($Name, '[A-Z]{2,}s(?![a-z])|[A-Z]+(?![a-z])|[A-Z][a-z]+|[a-z]+|\d+') | ForEach-Object { $_.Value }
    $text = ($words | ForEach-Object { if ($_ -cmatch '^[A-Z][a-z]') { $_.ToLower() } else { $_ } }) -join ' '
    $text.Substring(0, 1).ToUpper() + $text.Substring(1)
}

# What a setting is called in the window.
function Get-SettingTitle([string]$Name) { if ($SettingCards[$Name]) { $SettingCards[$Name][1] } else { Get-SettingLabel $Name } }

# Reads an exported settings file over settings.psd1 ($MainPath): @{ Values; Problems } (Problems:
# what in the file was ignored and why).
function Import-SettingsFile([string]$Path, [string]$MainPath) {
    $values = Read-Settings $MainPath $Path
    @{ Values = $values; Problems = @($script:SettingProblems) }
}

# What the settings page (launcher\SettingsPage.cs) shows: @{ Settings (one for each, in the order of settings.psd1);
# Base (settings.psd1's values); Current; Trouble (what's wrong with the files, or '') }.
function Get-SettingsPageData([string]$Root) {
    $main = Join-Path $Root 'settings.psd1'
    $base = Read-Settings $main $null
    $current = Read-Settings $main (Get-LocalSettingsPath $Root)
    $problems = @($SettingProblems | Where-Object { $_ })
    $trouble = if ($SettingsUnreadable) { "$SettingsUnreadable`n`nThe standard settings are shown here instead. Save keeps the old file next to the new one, as settings.local.psd1.broken- and the time." }
               elseif ($problems.Count) { "Some settings were left out.`n`n$(($problems | ForEach-Object { "- $_" }) -join "`n")`n`nWhat is used instead is shown here." } else { '' }
    $help = Get-SettingsHelp $main
    $all = foreach ($name in $help.Keys) {
        $kind = Get-SettingKind $name; $look = $SettingCards[$name]
        $text = if ($look -and $look[3]) { $look[3] } else { "$($help[$name].Help)" }
        if ($kind -eq 'list' -and $name -ne 'DisabledSteps') { $text = "$text One per line.".Trim() }
        $range = if ($SettingRanges.ContainsKey($name)) { $SettingRanges[$name] } else { @(0, [int]::MaxValue) }
        $words = $SettingChoiceTexts[$name]
        @{
            Name = $name; Section = $help[$name].Section; Kind = $kind; Title = Get-SettingTitle $name; Label = Get-SettingLabel $name
            Icon = $(if ($look) { $look[0] } else { 0xE713 }); Unit = $(if ($look) { $look[2] }); Help = $text; FileHelp = $help[$name].Help; Min = $range[0]; Max = $range[1]
            Choices = [string[]]@($SettingChoices[$name]); ChoiceTexts = [string[]]@($SettingChoices[$name] | ForEach-Object { if ($words -and $words[$_]) { $words[$_] } else { $_ } })
        }
    }
    @{ Settings = @($all); Base = $base; Current = $current; Trouble = $trouble }
}

# What's wrong with the values typed there: name -> reason, in their order.
function Get-SettingsPageProblems([Collections.IDictionary]$Values) {
    $problems = [ordered]@{}
    foreach ($name in $Values.Keys) {
        $value = $Values[$name]
        if ($why = Test-SettingValue $name $value) { $problems[$name] = if ($name -eq 'QuietHours') { 'needs two times like 22:00 and 07:00 (or switch it off)' } else { $why } }
        elseif ($value -is [hashtable] -and $value.ContainsKey('')) { $problems[$name] = 'has minutes without a step' }
        # (Only here: a list in a file isn't ignored for one bad line, or what it protects would be updated.)
        elseif ($name -eq 'WindowsUpdateSkipKBs' -and ($bad = @($value | Where-Object { "$_".Trim() -and "$_" -notmatch '\d{6,8}' })).Count) { $problems[$name] = "has a line without an update's number, like KB5034441: $($bad[0])" }
        elseif ($name -eq 'WingetExclude' -and ($bad = @($value | Where-Object { "$_".Trim() -match '\s' })).Count) { $problems[$name] = "needs the app's ID, like Mozilla.Firefox, not its name: $($bad[0])" }
    }
    $problems
}

# Writes the values changed there ($Unsaved: their names) over what the file says now: another page may have added to it
# meanwhile, an app to leave alone, say. $Known: what the page read or saved last. Returns what the file has then.
function Save-SettingsPageValues([string]$Root, [Collections.IDictionary]$Values, [string[]]$Unsaved, [Collections.IDictionary]$Known, [hashtable]$Base) {
    $local = Get-LocalSettingsPath $Root
    $write = [ordered]@{}
    foreach ($k in $Values.Keys) { $write[$k] = $Values[$k] }
    $now = Read-Settings (Join-Path $Root 'settings.psd1') $local
    if (-not $SettingsUnreadable) {
        foreach ($k in @($write.Keys)) {
            if ($Unsaved -notcontains $k) { $write[$k] = $now[$k] }
            elseif ($k -in 'KeepPackages', 'UnusedAppsIgnore') {
                $new = @($now[$k] | Where-Object { @($Known[$k]) -notcontains $_ })
                $write[$k] = [string[]]@(@($write[$k]) + $new | Where-Object { $_ } | Select-Object -Unique)
            }
        }
    }
    [void](Save-LocalSettings $local $write $Base)
    $write
}

# Puts the values that differ from $Base in a file for another PC; returns their names.
function Export-SettingsPageValues([string]$Path, [Collections.IDictionary]$Values, [hashtable]$Base) {
    Save-LocalSettings $Path $Values $Base @(
        "# Update Windows settings exported from $env:COMPUTERNAME on $(Get-Date -Format 'yyyy-MM-dd')."
        '# Import them in the settings (Import...), or copy this file to settings.local.psd1.')
}

# Has the schedule follow the saved settings; that needs admin rights, which Windows asks for if need be.
function Update-ScheduleFromSettings([string]$Root) {
    $script = Join-Path $Root 'update.ps1'
    if (Test-IsAdmin) { Register-UpdateTask $script (Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root)) }
    else { Restart-Elevated $script @{ Schedule = $true; Windowed = $true } }
}

# What "Clean up now" would delete with the saved settings, to ask before it does.
function Get-SavedCleanupQuestion([string]$Root) { Get-CleanupQuestion (Read-Settings (Join-Path $Root 'settings.psd1') (Get-LocalSettingsPath $Root)) }

# ----- A run in a window -----

# Starts update.ps1 with $Options in a hidden PowerShell; returns the process.
function Start-HiddenRun([string]$Root, [string[]]$Options) {
    $p = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" -Windowed $(ConvertTo-OptionText $Options)".TrimEnd()
    [void]$p.Handle   # keeps its exit code readable
    $p
}

# Windows' shutdown command; returns its exit code (0: it worked).
function Invoke-Shutdown([string]$Options) {
    cmd.exe /c "shutdown.exe $Options >nul 2>&1"
    $LASTEXITCODE
}

# The script a command runs in: what it prints goes to $Log as it comes, and errors count (exit code 1).
function New-CommandScript([string]$Command, [string]$Log) {
    @"
`$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
`$log = New-Object IO.StreamWriter '$($Log -replace "'", "''")', `$false, (New-Object Text.UTF8Encoding `$false)
`$log.AutoFlush = `$true
`$bad = `$false; `$part = ''; `$global:LASTEXITCODE = 0
try {
    & {
$Command
    } *>&1 | ForEach-Object {
        if (`$_ -is [Management.Automation.ErrorRecord]) {
            if ("`$(`$_.FullyQualifiedErrorId)" -notlike 'NativeCommandError*') { `$bad = `$true }
            "`$(`$_.Exception.Message)"
        } elseif (`$_ -is [Management.Automation.InformationRecord] -and `$_.MessageData -is [Management.Automation.HostInformationMessage]) {
            # Write-Host -NoNewline: what comes next is on the same line.
            `$part += "`$(`$_.MessageData.Message)"
            if (-not `$_.MessageData.NoNewLine) { `$part; `$part = '' }
        } else { `$_ }
    } | Out-String -Stream -Width 220 | ForEach-Object { `$log.WriteLine("`$_".TrimEnd()) }
} catch { `$bad = `$true; `$log.WriteLine("`$_") }
if (`$part) { `$log.WriteLine(`$part) }
if (`$LASTEXITCODE) { `$bad = `$true; `$log.WriteLine("(It ended with code `$LASTEXITCODE.)") }
`$log.Dispose()
exit [int]`$bad
"@
}

# ----- The first time -----

function Get-FirstStartMark([string]$Root) { Join-Path (Get-DataFolder $Root) 'update-logs\state\first-start.txt' }

function Save-FirstStartMark([string]$Root) {
    $mark = Get-FirstStartMark $Root
    New-Item -ItemType Directory -Force -Path (Split-Path $mark) | Out-Null
    Set-Content -LiteralPath $mark -Value (Get-AppVersion $Root) -Encoding UTF8
}

# True until the page has been answered, or a run has been made.
function Test-FirstStart([string]$Root) {
    -not (Test-Path -LiteralPath (Get-FirstStartMark $Root)) -and -not (Test-Path -LiteralPath (Join-Path (Get-DataFolder $Root) 'update-logs\history.csv'))
}

# The folder of another copy that this PC's scheduled runs or tray icon use, or $null.
function Get-OtherCopy([string]$Root) {
    $commands = @()
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) { $commands += @($task.Actions | ForEach-Object { "`"$($_.Execute)`" $($_.Arguments)" }) }
    $tray = (Get-ShortcutPaths).Tray
    if (Test-Path -LiteralPath $tray) { try { $l = (New-Object -ComObject WScript.Shell).CreateShortcut($tray); $commands += "`"$($l.TargetPath)`" $($l.Arguments)" } catch { } }
    foreach ($c in $commands) {
        if ($c -notmatch '"([^"]+)\\(update\.ps1|Update Windows\.exe)"') { continue }
        $folder = $Matches[1]
        if ($folder -ne $Root.TrimEnd('\') -and (Test-Path -LiteralPath (Join-Path $folder 'update-logs'))) { return $folder }
    }
}

# Copies the other copy's settings and logs here; the originals stay. Throws when files couldn't be copied.
function Copy-OtherCopy([string]$From, [string]$Root) {
    $data = Get-DataFolder $Root
    New-Item -ItemType Directory -Force -Path $data | Out-Null
    $own = Join-Path $From 'settings.local.psd1'
    if (Test-Path -LiteralPath $own) { Copy-Item -LiteralPath $own -Destination (Get-LocalSettingsPath $Root) -Force }
    & robocopy.exe (Join-Path $From 'update-logs') (Join-Path $data 'update-logs') /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    $code = $LASTEXITCODE; $global:LASTEXITCODE = 0
    if ($code -ge 8) { throw "some of the reports in $From could not be copied" }
}

# What the switches start as: off, or as the other copy has it, or this one had it already.
function Get-FirstStartChoices([string]$Root, [string]$Other) {
    # The schedule would run as the wrong account: it can't be switched on here then.
    $wrong = Test-OtherAccount
    $owner = Get-OtherTaskOwner   # another account's schedule does it for the whole PC
    $on = -not $wrong -and -not $owner -and [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
    if (-not $Other) {
        $c = @{ Schedule = $on; Owner = $owner; WrongAccount = $wrong; Tray = -not $wrong; Desktop = -not $wrong -and (Test-Shortcut 'Desktop'); Pip = $false; Bin = $false }
        $own = Get-LocalSettingsPath $Root
        if (Test-Path -LiteralPath $own) { $had = Read-Settings (Join-Path $Root 'settings.psd1') $own; $c.Pip = $had.UpgradeAllPipPackages; $c.Bin = $had.RecycleBinAgeDays -gt 0 }
        return $c
    }
    $had = Read-Settings (Join-Path $Root 'settings.psd1') (Join-Path $Other 'settings.local.psd1')
    @{ Schedule = $on; Owner = $owner; WrongAccount = $wrong; Tray = -not $wrong -and (Test-Shortcut 'Tray'); Desktop = -not $wrong -and (Test-Shortcut 'Desktop'); Pip = $had.UpgradeAllPipPackages; Bin = $had.RecycleBinAgeDays -gt 0 }
}

# All that the first page says: @{ Other; Choices; Days; Time; Wakes; WrongText }.
function Get-FirstStartPage([string]$Root) {
    $other = Get-OtherCopy $Root
    $had = Read-Settings (Join-Path $Root 'settings.psd1') $(if ($other) { Join-Path $other 'settings.local.psd1' })
    @{ Other = $other; Choices = Get-FirstStartChoices $Root $other; Days = $(if (@($had.ScheduleDays).Count -ge 7) { 'day' } else { $had.ScheduleDays -join ', ' })
       Time = $had.ScheduleTime; Wakes = [bool]$had.ScheduleWakePC; WrongText = Get-OtherAccountText }
}

# Does what was chosen ($Choices: Bring, Schedule, Tray, Desktop, Pip, Bin); needs admin rights for the schedule.
function Set-FirstStart([string]$Root, [hashtable]$Choices, [string]$Other) {
    if ($Other) {
        # The old tray icon makes way for this one (they show the same icon, and only one runs).
        foreach ($p in Get-ScriptProcesses (Join-Path $Other 'update.ps1')) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
        if ($Choices.Bring) { Copy-OtherCopy $Other $Root }
    }
    New-Item -ItemType Directory -Force -Path (Get-DataFolder $Root) | Out-Null
    $main = Join-Path $Root 'settings.psd1'; $local = Get-LocalSettingsPath $Root
    $base = Read-Settings $main $null
    $values = Read-Settings $main $local
    $values.UpgradeAllPipPackages = [bool]$Choices.Pip
    if (-not $Choices.Bin) { $values.RecycleBinAgeDays = 0 } elseif ($values.RecycleBinAgeDays -le 0) { $values.RecycleBinAgeDays = 30 }
    if ($Other -and -not $Choices.Bring -and $Choices.Schedule) {   # when the page said it would run
        $had = Read-Settings $main (Join-Path $Other 'settings.local.psd1')
        foreach ($k in 'ScheduleDays', 'ScheduleTime') { $values[$k] = $had[$k] }
    }
    [void](Save-LocalSettings $local $values $base)

    if ($Choices.Schedule) { Register-UpdateTask (Join-Path $Root 'update.ps1') $values } elseif (-not (Get-OtherTaskOwner)) { [void](Unregister-UpdateTask) }
    if ($Choices.Tray) { Set-Shortcut 'Tray' $Root } else { Set-Shortcut 'Tray' $Root -Remove }
    if ($Other -and $Choices.Desktop) {   # one that opens the other copy makes way
        $shared = (Get-ShortcutPaths).Shared
        if ($shared) { Remove-Item -LiteralPath $shared -Force -ErrorAction SilentlyContinue }
        Set-Shortcut 'Desktop' $Root
    } elseif ([bool]$Choices.Desktop -ne (Test-Shortcut 'Desktop')) { Set-Shortcut 'Desktop' $Root -Remove:(-not $Choices.Desktop) }

    Save-FirstStartMark $Root
}
