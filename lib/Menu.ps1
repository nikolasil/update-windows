# The menu (menu.cmd, update.ps1 -Menu): a window with everything in one place, on tabs like the
# settings window. It runs as administrator, so the runs it starts don't ask again; each opens in
# a window of its own while the menu stays open and keeps its status up to date.

# The menu's entries: Tab, Label, Help, and what to do - Args for update.ps1 (Wait: keep its window
# open at the end), or an Action name. The labels of switches say what a click will do.
# $CleanupTotal: how much space what the cleanup cleans takes up (Format-CleanupTotal).
function Get-MenuItems([bool]$Scheduled, [bool]$Desktop, [bool]$Tray, [string]$CleanupTotal = 'Measuring how much space they take up...') {
    @(
        @{ Key = 'update'; Tab = 'Update'; Label = 'Update everything'; Args = @()
           Help = 'Runs every step: Windows Update, apps, tools, health checks and cleanup. Takes 5-30 minutes.' }
        @{ Key = 'check'; Tab = 'Update'; Label = 'Check what would update'; Args = @('-Check')
           Help = 'Lists the updates that are waiting, installing nothing.' }
        @{ Key = 'stop'; Tab = 'Update'; Label = 'Stop the run'; Action = 'Stop'
           Help = 'While a run is going on: stops the step running now, and the rest are not run. The report says what was done.' }
        @{ Key = 'cleanup'; Tab = 'Update'; Label = 'Clean up now'; Args = @('-Only', 'Disk cleanup')
           Help = "Runs the Disk cleanup step only (what it removes is on the Cleanup tab of the settings). $CleanupTotal" }
        @{ Key = 'unused'; Tab = 'Update'; Label = 'Show the unused apps'; Action = 'UnusedApps'
           Help = "Apps you haven't opened in a while and the space they take (as of the last run). Tick some to uninstall them, or to leave them out of the list." }
        @{ Key = 'gaming'; Tab = 'Update'; Label = 'Repair Gaming Services'; Action = 'RepairGaming'
           Help = 'Reinstalls Microsoft Gaming Services (Xbox app games and Game Pass): the usual fix when it keeps crashing, or games won''t install or start.' }
        @{ Key = 'duplicates'; Tab = 'Update'; Label = 'Remove duplicate files'; Action = 'Duplicates'
           Help = 'The files stored more than once that the last search found: tick the copies to send to the Recycle Bin.' }
        @{ Key = 'biggest'; Tab = 'Update'; Label = 'Show the biggest files'; Action = 'Biggest'
           Help = "A drive's 200 biggest files, with a button to show one in File Explorer." }
        @{ Key = 'olddrivers'; Tab = 'Update'; Label = 'Remove old driver versions'; Action = 'OldDrivers'
           Help = "Old versions of drivers Windows keeps after installing newer ones (graphics drivers leave a gigabyte or more each time). Tick the ones to remove." }
        @{ Key = 'only'; Tab = 'Update'; Label = 'Update only the ticked steps'; Action = 'Only'
           Help = 'Tick the steps to run below, then click. Point at a step for when it last ran and how it went.' }
        @{ Key = 'skip'; Tab = 'Update'; Label = 'Update all but the ticked steps'; Action = 'Skip'
           Help = 'Runs every step except the ones ticked above.' }
        @{ Key = 'dashboard'; Tab = 'Reports'; Label = 'Show the dashboard'; Action = 'Dashboard'
           Help = "The PC at a glance: its health score (security, drives, crashes, backups, space), the free space, the last run and the checks that need a look, with buttons for what you do most." }
        @{ Key = 'report'; Tab = 'Reports'; Label = 'Open the last report'; Action = 'Report'
           Help = "The last run's results, what changed, warnings, and how long each step took." }
        @{ Key = 'history'; Tab = 'Reports'; Label = 'Open the history'; Action = 'History'
           Help = 'Every run in one table, with charts of free space, crashes, startup time and drive health.' }
        @{ Key = 'undo'; Tab = 'Reports'; Label = 'Go back to an older version'; Action = 'Undo'
           Help = "What a run updated (winget, npm, pip, VS Code, Chocolatey, PowerShell modules). Pick one to put back the version from before, and keep it there if you like." }
        @{ Key = 'compare'; Tab = 'Reports'; Label = 'Compare two runs'; Action = 'Compare'
           Help = 'Pick two runs to see side by side how each step went, the measurements, and the apps and packages that differ.' }
        @{ Key = 'logs'; Tab = 'Reports'; Label = "Open a step's log"; Action = 'Logs'
           Help = "Every step's log, day by day, with a box to show only the lines with a word in them." }
        @{ Key = 'cleanups'; Tab = 'Reports'; Label = 'Show what cleanup removed'; Action = 'CleanupRecords'
           Help = 'The list of what the last Disk cleanup removed: each file, the Recycle Bin items and the caches, with their sizes. Older lists are in update-logs\Cleanup records.' }
        @{ Key = 'support'; Tab = 'Reports'; Label = 'Make a support bundle'; Action = 'Support'
           Help = "One zip to send to someone helping with a problem: the last run's report, transcript and summary, the logs of the steps that went wrong, and this PC's details. Never settings.local.psd1 or private values." }
        @{ Key = 'restore'; Tab = 'Reports'; Label = 'Show the restore points'; Action = 'RestorePoints'
           Help = 'The points System Restore can take Windows back to, and the space they use. The Restore point step makes one before a run (at most one a day).' }
        @{ Key = 'clear'; Tab = 'Reports'; Label = 'Clear all runs and history'; Action = 'ClearHistory'
           Help = "Moves every run's report and logs, the history and its charts to the Recycle Bin (asks first). The driver backups are kept." }
        @{ Key = 'list'; Tab = 'Reports'; Label = 'Show the steps'; Args = @('-List'); Wait = $true
           Help = "Every step, whether it would run, and its time limit; and tools found that aren't updated yet." }
        @{ Key = 'doctor'; Tab = 'Setup'; Label = 'Check this setup'; Args = @('-Doctor'); Wait = $true
           Help = "Quick checks of what runs need: winget and its sources, the internet, the schedule, the settings, free space, the logs folder." }
        @{ Key = 'settings'; Tab = 'Setup'; Label = 'Settings'; Args = @('-Settings')
           Help = 'Change the settings in a window: schedule, restarting, checks, what gets updated, alerts.' }
        @{ Key = 'startup'; Tab = 'Setup'; Label = 'Choose what starts with Windows'; Action = 'Startup'
           Help = 'Everything that starts with Windows, each with a switch (like Task Manager > Startup apps).' }
        @{ Key = 'reinstall'; Tab = 'Setup'; Label = "Install apps from a run's lists"; Action = 'Reinstall'
           Help = "Installs what was installed at a run (winget, Chocolatey, npm, pip, VS Code, PowerShell modules): for a new PC, or to get back what went missing." }
        if ($Scheduled) { @{ Key = 'schedule'; Tab = 'Setup'; Label = 'Turn the scheduled runs off'; Args = @('-Unschedule')
           Help = 'Stop updating by itself (the settings keep the schedule for later).' } }
        else { @{ Key = 'schedule'; Tab = 'Setup'; Label = 'Turn the scheduled runs on'; Args = @('-Schedule')
           Help = 'Update by itself on the days and time in the settings (Schedule tab).' } }
        if ($Desktop) { @{ Key = 'desktop'; Tab = 'Setup'; Label = 'Remove the desktop shortcut'; Action = 'NoDesktop'
           Help = "Takes 'Update Windows' off the desktop." } }
        else { @{ Key = 'desktop'; Tab = 'Setup'; Label = 'Add a desktop shortcut'; Action = 'Desktop'
           Help = "Puts 'Update Windows' on the desktop; it opens this menu." } }
        if ($Tray) { @{ Key = 'tray'; Tab = 'Setup'; Label = 'Stop the tray icon at sign-in'; Action = 'NoTray'
           Help = "The tray icon no longer starts when you sign in (close the running one from its right-click menu)." } }
        else { @{ Key = 'tray'; Tab = 'Setup'; Label = 'Show the tray icon'; Action = 'Tray'
           Help = 'A dot by the clock - green, yellow or red for the last run - now and whenever you sign in.' } }
        @{ Key = 'uninstall'; Tab = 'Setup'; Label = 'Remove Update Windows from this PC'; Args = @('-Uninstall')
           Help = 'Lists what it set up (the schedule, shortcuts, tray icon, Go back links, Event Log source) and removes it when you say so; the logs only if you want. Then you delete the folder.' }
    )
}

# One line about the last run, from update-logs\history.csv.
function Get-LastRunText($History) {
    $rows = @($History)
    if (-not $rows.Count) { return 'Last run: none yet.' }
    $last = ($rows | Sort-Object Run | Select-Object -Last 1).Run
    $steps = @($rows | Where-Object { $_.Run -eq $last })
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

# Starts update.ps1 in a window of its own (as administrator, like the menu). $Wait keeps the
# window open at the end, for output that would otherwise vanish (-List).
function Start-UpdateScript([string]$Script, [string[]]$Arguments, [bool]$Wait) {
    # Options (-List) as they are - quoted, update.ps1 would take one for a step name; values quoted.
    $quoted = @($Arguments | ForEach-Object { if ($_ -match '^-\w+$') { $_ } else { "'$($_ -replace "'", "''")'" } }) -join ' '
    $command = "& '$($Script -replace "'", "''")' $quoted"
    if ($Wait) { $command += "; Read-Host 'Press Enter to close'" }
    Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', $command
}

# Does what a menu entry says. $Steps: the steps ticked for "Update only the ticked steps".
# $AskYesNo: asks a yes/no question (the window shows a message box), true for yes; without it,
# nothing that asks first is done. Returns a message to show, or $null.
function Invoke-MenuItem([hashtable]$Item, [string]$Root, [string[]]$Steps, [scriptblock]$AskYesNo = { $false }) {
    $script = Join-Path $Root 'update.ps1'
    if ($Item.ContainsKey('Args')) { Start-UpdateScript $script $Item.Args ([bool]$Item.Wait); return $null }
    switch ($Item.Action) {
        'Only' {
            $picked = @($Steps | Where-Object { "$_".Trim() })
            if (-not $picked.Count) { return 'Tick the steps to run first.' }
            Start-UpdateScript $script @('-Only', ($picked -join ',')) $false
        }
        'Skip' {
            $picked = @($Steps | Where-Object { "$_".Trim() })
            if (-not $picked.Count) { return 'Tick the steps to leave out first.' }
            Start-UpdateScript $script @('-Skip', ($picked -join ',')) $false
        }
        'Stop' {
            if (-not (Test-RunInProgress)) { return 'No run is going on.' }
            $p = Get-RunProgress $Run.LogRoot
            $now = if ($p) { " It's on $(Format-RunProgress $p)." }
            if (-not (& $AskYesNo "Stop the run?$now`n`nThe step running now is stopped, and the steps after it are not run.")) { return $null }
            Request-RunStop $Run.LogRoot
            return "Stopping the run. Its window says when it's done; the report lists what was stopped."
        }
        'Report' {
            $report = Get-LastReportPath $Run.LogRoot
            if ($report) { Start-Process $report } else { return 'No reports yet.' }
        }
        'History' {
            $page = Join-Path $Run.LogRoot 'History.html'
            if (Test-Path -LiteralPath $page) { Start-Process $page } else { return 'No runs recorded yet.' }
        }
        'RestorePoints' { Show-RestorePoints }
        'UnusedApps' { return Show-UnusedApps $Root }
        'Undo' { return Show-UndoWindow $Root }
        'Compare' { return Show-CompareRuns }
        'OldDrivers' { return Show-OldDrivers }
        'Biggest' { return Show-BiggestFiles }
        'Duplicates' { return Show-DuplicateFiles }
        'RepairGaming' {
            if (-not @(Get-AppxPackage -AllUsers Microsoft.GamingServices -ErrorAction SilentlyContinue).Count) { return "Gaming Services isn't installed." }
            if (-not (& $AskYesNo "Reinstall Gaming Services?`n`nIt's removed and installed again from the Microsoft Store, in a window of its own. Xbox app games stay installed; close them first.")) { return $null }
            [void](New-SafetyRestorePoint 'repairing Gaming Services')
            Start-CommandWindow (Get-GamingServicesRepairCommand)
            return 'Reinstalling Gaming Services in its own window. Restart the PC afterwards.'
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
        'Reinstall' { return Show-ReinstallWindow }
        'ClearHistory' {
            if (Test-RunInProgress) { return 'A run is going on. Clear the runs once it has finished.' }
            $items = @(Get-RunDataItems $Run.LogRoot)
            if (-not $items.Count) { return 'There are no runs to clear.' }
            $question = "Move every run's report and logs, the history and its charts ($(Format-Size (Get-RunDataSize $items))) to the Recycle Bin?`n`n" +
                        'The driver backups are kept, and so is what the checks compare with next time (the state folder).'
            if (-not (& $AskYesNo $question)) { return $null }
            $failed = Clear-RunData $items
            if ($failed) { return "Moved to the Recycle Bin, except $failed item(s) in use." }
            return 'All runs and the history are in the Recycle Bin; restore them from there if you need them.'
        }
        'Desktop' { Set-Shortcut 'Desktop' $Root }
        'NoDesktop' { Set-Shortcut 'Desktop' $Root -Remove }
        'Tray' { Set-Shortcut 'Tray' $Root }
        'NoTray' { Set-Shortcut 'Tray' $Root -Remove }
    }
    $null
}

# The window: @{ Form; Tabs; Status; LastRun; Buttons and Helps (Key -> button, label); Steps (the
# list to tick steps in) }.
# Update-MenuForm fills in the status and the switches' labels.
function New-MenuForm([string]$Root) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $font = New-Object Drawing.Font('Segoe UI', 9)
    $bold = New-Object Drawing.Font($font, [Drawing.FontStyle]::Bold)
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'Update Windows'; Width = 720; Height = 580; StartPosition = 'CenterScreen'; Font = $font
        MinimumSize = New-Object Drawing.Size(600, 420)
    }

    # Top: how the last run went, and whether runs are scheduled.
    $head = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Top'; FlowDirection = 'TopDown'; WrapContents = $false; AutoSize = $true; Padding = '12,10,12,6' }
    $lastRun = New-Object Windows.Forms.Label -Property @{ AutoSize = $true; Font = (New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)); MaximumSize = New-Object Drawing.Size(660, 0) }
    $status = New-Object Windows.Forms.Label -Property @{ AutoSize = $true; ForeColor = [Drawing.Color]::DimGray; MaximumSize = New-Object Drawing.Size(660, 0); Margin = '3,4,3,0' }
    $head.Controls.AddRange(@($lastRun, $status))

    $tabs = New-Object Windows.Forms.TabControl -Property @{ Dock = 'Fill' }
    $pages = [ordered]@{}
    $buttons = @{}; $helps = @{}
    $steps = New-Object Windows.Forms.CheckedListBox -Property @{ CheckOnClick = $true; Width = 320; Height = 190; Margin = '0,6,0,0' }
    [void]$steps.Items.AddRange([object[]](Get-StepNames $Root))
    # Point at a step: when it last ran, how it went and how long it usually takes (Update-MenuForm
    # fills in the texts).
    $stepTip = New-Object Windows.Forms.ToolTip -Property @{ AutoPopDelay = 20000; InitialDelay = 300 }
    $tipState = @{ Tips = @{}; Index = -1 }
    $steps.add_MouseMove({
        param($list, $e)
        $i = $list.IndexFromPoint($e.Location)
        if ($i -eq $tipState.Index) { return }
        $tipState.Index = $i
        $text = if ($i -ge 0) { $t = $tipState.Tips["$($list.Items[$i])"]; if ($t) { $t } else { 'Not run yet.' } } else { '' }
        $stepTip.SetToolTip($list, $text)
    }.GetNewClosure())
    foreach ($item in (Get-MenuItems $false $false $false)) {
        if (-not $pages.Contains($item.Tab)) {
            $page = New-Object Windows.Forms.TabPage -Property @{ Text = $item.Tab; Padding = '8,8,8,8' }
            $grid = New-Object Windows.Forms.TableLayoutPanel -Property @{ Dock = 'Fill'; AutoScroll = $true; ColumnCount = 2 }
            [void]$grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
            [void]$grid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
            [void]$page.Controls.Add($grid); [void]$tabs.TabPages.Add($page)
            $pages[$item.Tab] = $grid
        }
        $grid = $pages[$item.Tab]
        # Left: the button. Right: what it does, like the help text in the settings window.
        $button = New-Object Windows.Forms.Button -Property @{ Text = $item.Label; Width = 230; Height = 30; Margin = '0,0,12,14'; Tag = $item.Key }
        $buttons[$item.Key] = $button
        $cell = New-Object Windows.Forms.FlowLayoutPanel -Property @{ FlowDirection = 'TopDown'; WrapContents = $false; AutoSize = $true; Margin = '0,0,0,14' }
        $helps[$item.Key] = New-Object Windows.Forms.Label -Property @{ Text = $item.Help; AutoSize = $true; MaximumSize = New-Object Drawing.Size(400, 0); ForeColor = [Drawing.Color]::DimGray; Padding = '0,7,0,0' }
        [void]$cell.Controls.Add($helps[$item.Key])
        if ($item.Key -eq 'only') { [void]$cell.Controls.Add($steps) }
        $row = $grid.RowCount
        $grid.RowCount = $row + 1
        [void]$grid.RowStyles.Add((New-Object Windows.Forms.RowStyle('AutoSize')))
        $grid.Controls.Add($button, 0, $row)
        $grid.Controls.Add($cell, 1, $row)
    }

    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Bottom'; FlowDirection = 'RightToLeft'; Height = 44; Padding = '8,6,8,6' }
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; Width = 90; DialogResult = 'Cancel' }
    $note = New-Object Windows.Forms.Label -Property @{ Text = 'Runs open in a window of their own; this menu stays open.'; AutoSize = $true; Padding = '0,7,12,0'; ForeColor = [Drawing.Color]::DimGray }
    $bar.Controls.AddRange(@($close, $note))
    # Docked controls are laid out in reverse order of adding: the tabs fill what the others leave.
    $form.Controls.Add($tabs); $form.Controls.Add($head); $form.Controls.Add($bar)
    $form.CancelButton = $close

    @{
        Form = $form; Tabs = $tabs; LastRun = $lastRun; Status = $status; Buttons = $buttons; Helps = $helps; Steps = $steps; Root = $Root; StepTips = $tipState
        Cleanup = @{ Job = $null; Total = $null; Due = $true }   # see Update-MenuCleanup
    }
}

# The cleanup entry's help text, with how much space what it cleans takes up. Measured in the
# background (it takes a few seconds): when the menu opens, and again after each run ($Running: a
# run is going on now). Call it again to pick up the result.
function Update-MenuCleanup($Ui, [bool]$Running) {
    $c = $Ui.Cleanup
    if ($c.Job) {
        $sizes = Receive-CleanupSizes $c.Job
        if ($null -ne $sizes) { $c.Job = $null; $c.Total = Format-CleanupTotal $sizes }
    } elseif ($c.Due -and -not $Running) {
        $settings = Read-Settings (Join-Path $Ui.Root 'settings.psd1') (Join-Path $Ui.Root 'settings.local.psd1')
        $c.Job = Start-CleanupSizes $settings
        $c.Due = $false
    }
    if ($Running) { $c.Due = $true }
    $total = if ($c.Total) { $c.Total } else { 'Measuring how much space they take up...' }
    $Ui.Helps['cleanup'].Text = (Get-MenuItems $false $false $false $total | Where-Object { $_.Key -eq 'cleanup' }).Help
}

# Re-reads the status into the window ($Ui from New-MenuForm) and relabels the switches (the
# schedule, the shortcuts), with their help text.
function Update-MenuForm($Ui) {
    $scheduled = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
    foreach ($i in (Get-MenuItems $scheduled (Test-Shortcut 'Desktop') (Test-Shortcut 'Tray'))) { $Ui.Buttons[$i.Key].Text = $i.Label; $Ui.Helps[$i.Key].Text = $i.Help }
    $history = @(Get-RunHistory)
    $tray = Get-TrayStatus $history (Test-RunInProgress)
    $running = $tray.Color -eq 'blue'
    $progress = if ($running) { Get-RunProgress $Run.LogRoot }
    $Ui.LastRun.Text = if ($progress) { "A run is going on: $(Format-RunProgress $progress)." } elseif ($running) { 'A run is going on...' } else { Get-LastRunText $history }
    $Ui.Buttons['stop'].Enabled = $running
    $Ui.StepTips.Tips = Get-StepTips $history
    $Ui.LastRun.ForeColor = Get-ThemeColor $(switch ($tray.Color) {
        'green' { [Drawing.Color]::FromArgb(26, 127, 55) } 'yellow' { [Drawing.Color]::FromArgb(154, 103, 0) }
        'red' { [Drawing.Color]::FromArgb(209, 36, 47) } 'blue' { [Drawing.Color]::FromArgb(9, 105, 218) }
        default { [Drawing.SystemColors]::ControlText }
    })
    $Ui.Status.Text = (@(Get-UpdateTaskStatus) + @(Get-DriverBackupsText $Run.LogRoot) | Where-Object { $_ }) -join "`n"
    Update-MenuCleanup $Ui ($tray.Color -eq 'blue')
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

# The restore points window: @{ Form; List; Summary; OpenButton; CreateButton }.
function New-RestorePointsForm($Points, [string]$Space) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'Update Windows - restore points'; Width = 680; Height = 420; StartPosition = 'CenterParent'
        Font = New-Object Drawing.Font('Segoe UI', 9); MinimumSize = New-Object Drawing.Size(560, 300)
    }
    $summary = New-Object Windows.Forms.Label -Property @{ Dock = 'Top'; AutoSize = $false; Height = 52; Padding = '12,10,12,4' }
    $list = New-Object Windows.Forms.ListView -Property @{ Dock = 'Fill'; View = 'Details'; FullRowSelect = $true; GridLines = $true; HeaderStyle = 'Nonclickable' }
    [void]$list.Columns.Add('Created', 170); [void]$list.Columns.Add('What', 130); [void]$list.Columns.Add('Description', 340)
    $bar = New-Object Windows.Forms.FlowLayoutPanel -Property @{ Dock = 'Bottom'; FlowDirection = 'RightToLeft'; Height = 44; Padding = '8,6,8,6' }
    $close = New-Object Windows.Forms.Button -Property @{ Text = 'Close'; Width = 90; DialogResult = 'Cancel' }
    $open = New-Object Windows.Forms.Button -Property @{ Text = 'Open System Restore'; Width = 160 }
    $create = New-Object Windows.Forms.Button -Property @{ Text = 'Create one now'; Width = 130 }
    $note = New-Object Windows.Forms.Label -Property @{ Text = 'System Restore takes Windows back to one of these.'; AutoSize = $true; Padding = '0,7,12,0'; ForeColor = [Drawing.Color]::DimGray }
    $bar.Controls.AddRange(@($close, $open, $create, $note))
    $form.Controls.Add($list); $form.Controls.Add($summary); $form.Controls.Add($bar)
    $form.CancelButton = $close
    $ui = @{ Form = $form; List = $list; Summary = $summary; OpenButton = $open; CreateButton = $create }
    Set-RestorePointsView $ui $Points $Space
    $ui
}

# Fills the window ($Ui from New-RestorePointsForm) with the restore points, newest first.
function Set-RestorePointsView($Ui, $Points, [string]$Space) {
    $points = @($Points)
    $Ui.Summary.Text = $(if ($points.Count) { "$($points.Count) restore point(s); the newest is from $($points[0].Created.ToString('dddd d MMMM yyyy, HH:mm'))." }
                         else { 'No restore points. (System Restore may be off for the Windows drive; the Restore point step turns it on.)' }) +
                       $(if ($Space) { "`nThey use $Space on $env:SystemDrive (RestorePointMaxGB in the settings)." })
    $Ui.List.Items.Clear()
    foreach ($p in $points) {
        $row = New-Object Windows.Forms.ListViewItem($p.Created.ToString('yyyy-MM-dd HH:mm'))
        [void]$row.SubItems.Add("$($p.Type)"); [void]$row.SubItems.Add("$($p.Description)")
        [void]$Ui.List.Items.Add($row)
    }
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
function Get-GamingServicesRepairCommand {
    "Get-AppxPackage -AllUsers Microsoft.GamingServices | Remove-AppxPackage -AllUsers`n" +
    'winget install --id 9MWPM2CQNLHN --source msstore --accept-package-agreements --accept-source-agreements'
}

function Show-RestorePoints {
    try { $points = Get-RestorePoints }
    catch { [void](Show-Message @("Couldn't read the restore points: $_", 'Update Windows', 'OK', 'Warning')); return }
    $ui = New-RestorePointsForm $points (Get-RestorePointSpace)
    $ui.OpenButton.add_Click({ Start-Process rstrui.exe })
    # No GetNewClosure: the handler runs during ShowDialog, inside this function.
    $ui.CreateButton.add_Click({
        $ui.Form.UseWaitCursor = $true; $ui.CreateButton.Enabled = $false
        [Windows.Forms.Application]::DoEvents()
        try { $message = New-RestorePointNow }
        finally { $ui.Form.UseWaitCursor = $false; $ui.CreateButton.Enabled = $true }
        try { Set-RestorePointsView $ui (Get-RestorePoints) (Get-RestorePointSpace) } catch { }
        [void](Show-Message @($ui.Form, $message, 'Update Windows', 'OK', 'Information'))
    })
    Set-WindowTheme $ui.Form
    try { [void]$ui.Form.ShowDialog() } finally { $ui.Form.Dispose() }
}

# What the menu shows when you point at a step in its list, from history.csv rows: step name ->
# when it last ran, how it went, its note, and how long it usually takes.
function Get-StepTips($History) {
    $tips = @{}
    foreach ($g in @($History | Group-Object Step)) {
        $rows = @($g.Group | Sort-Object Run)
        $last = $rows[-1]
        $ok = @($rows | Where-Object { $_.Status -like 'OK*' } | ForEach-Object { [double]$_.Minutes })
        $usual = if ($ok.Count) { "usually $([math]::Round((Get-Median $ok), 1)) min" } else { 'no successful run yet' }
        $tips[$g.Name] = "Last run $($last.Run): $($last.Status)$(if ($last.Note) { " - $($last.Note)" })`n" +
                         "$($ok.Count) of $($rows.Count) runs OK; $usual."
    }
    $tips
}

# Hides (or shows again) this PowerShell's console window: an empty window behind the menu.
function Set-ConsoleVisible([bool]$Visible) {
    try {
        if (-not ('Win32.ConsoleWindow' -as [type])) {
            Add-Type -Namespace Win32 -Name ConsoleWindow -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
'@
        }
        $h = [Win32.ConsoleWindow]::GetConsoleWindow()
        if ($h -ne [IntPtr]::Zero) { [void][Win32.ConsoleWindow]::ShowWindow($h, $(if ($Visible) { 5 } else { 0 })) }
    } catch { }
}

function Show-Menu([string]$Root) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $ui = New-MenuForm $Root
    $form = $ui.Form; $steps = $ui.Steps
    # No GetNewClosure: the handlers run inside this function (during ShowDialog), so they see these
    # variables and the script's functions.
    foreach ($b in $ui.Buttons.Values) {
        $b.add_Click({
            param($button)
            $scheduled = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
            $item = Get-MenuItems $scheduled (Test-Shortcut 'Desktop') (Test-Shortcut 'Tray') | Where-Object { $_.Key -eq $button.Tag }
            $ask = { param($Question) (Show-Message @($form, $Question, 'Update Windows', 'YesNo', 'Warning')) -eq 'Yes' }
            try { $message = Invoke-MenuItem $item $Root ([string[]]@($steps.CheckedItems | ForEach-Object { "$_" })) $ask }
            catch { $message = "That didn't work: $_" }
            if ($message) { [void](Show-Message @($form, $message, 'Update Windows', 'OK', 'Information')) }
            Update-MenuForm $ui
        })
    }
    # A run may start or finish meanwhile, from here or elsewhere: keep the status current.
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 5000 }
    $timer.add_Tick({ try { Update-MenuForm $ui } catch { Write-WindowError 'Menu' $_ } })
    # The space the cleanup would free shows up as soon as it's measured.
    $soon = New-Object Windows.Forms.Timer -Property @{ Interval = 1000 }
    $soon.add_Tick({ try { if ($ui.Cleanup.Job) { Update-MenuCleanup $ui $false } } catch { $soon.Stop(); Write-WindowError 'Menu (cleanup size)' $_ } })
    Update-MenuForm $ui
    $timer.Start(); $soon.Start()
    Set-ConsoleVisible $false
    Set-WindowTheme $form
    try { [void]$form.ShowDialog() } finally { $timer.Dispose(); $soon.Dispose(); Set-ConsoleVisible $true }
}
