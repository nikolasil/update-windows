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
        @{ Key = 'cleanup'; Tab = 'Update'; Label = 'Clean up now'; Args = @('-Only', 'Disk cleanup')
           Help = "Runs the Disk cleanup step only (what it removes is on the Cleanup tab of the settings). $CleanupTotal" }
        @{ Key = 'only'; Tab = 'Update'; Label = 'Update only the ticked steps'; Action = 'Only'
           Help = 'Tick the steps to run below, then click.' }
        @{ Key = 'report'; Tab = 'Reports'; Label = 'Open the last report'; Action = 'Report'
           Help = "The last run's results, what changed, warnings, and how long each step took." }
        @{ Key = 'history'; Tab = 'Reports'; Label = 'Open the history'; Action = 'History'
           Help = 'Every run in one table, with charts of free space, crashes, startup time and drive health.' }
        @{ Key = 'list'; Tab = 'Reports'; Label = 'Show the steps'; Args = @('-List'); Wait = $true
           Help = "Every step, whether it would run, and its time limit; and tools found that aren't updated yet." }
        @{ Key = 'settings'; Tab = 'Setup'; Label = 'Settings'; Args = @('-Settings')
           Help = 'Change the settings in a window: schedule, restarting, checks, what gets updated, alerts.' }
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
# Returns a message to show, or $null.
function Invoke-MenuItem([hashtable]$Item, [string]$Root, [string[]]$Steps) {
    $script = Join-Path $Root 'update.ps1'
    if ($Item.ContainsKey('Args')) { Start-UpdateScript $script $Item.Args ([bool]$Item.Wait); return $null }
    switch ($Item.Action) {
        'Only' {
            $picked = @($Steps | Where-Object { "$_".Trim() })
            if (-not $picked.Count) { return 'Tick the steps to run first.' }
            Start-UpdateScript $script @('-Only', ($picked -join ',')) $false
        }
        'Report' {
            $report = Get-LastReportPath $Run.LogRoot
            if ($report) { Start-Process $report } else { return 'No reports yet.' }
        }
        'History' {
            $page = Join-Path $Run.LogRoot 'History.html'
            if (Test-Path -LiteralPath $page) { Start-Process $page } else { return 'No runs recorded yet.' }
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
        Form = $form; Tabs = $tabs; LastRun = $lastRun; Status = $status; Buttons = $buttons; Helps = $helps; Steps = $steps; Root = $Root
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
    $Ui.LastRun.Text = if ($tray.Color -eq 'blue') { 'A run is going on...' } else { Get-LastRunText $history }
    $Ui.LastRun.ForeColor = switch ($tray.Color) {
        'green' { [Drawing.Color]::FromArgb(26, 127, 55) } 'yellow' { [Drawing.Color]::FromArgb(154, 103, 0) }
        'red' { [Drawing.Color]::FromArgb(209, 36, 47) } 'blue' { [Drawing.Color]::FromArgb(9, 105, 218) }
        default { [Drawing.SystemColors]::ControlText }
    }
    $Ui.Status.Text = Get-UpdateTaskStatus
    Update-MenuCleanup $Ui ($tray.Color -eq 'blue')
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
            try { $message = Invoke-MenuItem $item $Root ([string[]]@($steps.CheckedItems | ForEach-Object { "$_" })) }
            catch { $message = "That didn't work: $_" }
            if ($message) { [void][Windows.Forms.MessageBox]::Show($form, $message, 'Update Windows', 'OK', 'Information') }
            Update-MenuForm $ui
        })
    }
    # A run may start or finish meanwhile, from here or elsewhere: keep the status current.
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 5000 }
    $timer.add_Tick({ Update-MenuForm $ui })
    # The space the cleanup would free shows up as soon as it's measured.
    $soon = New-Object Windows.Forms.Timer -Property @{ Interval = 1000 }
    $soon.add_Tick({ if ($ui.Cleanup.Job) { Update-MenuCleanup $ui $false } })
    Update-MenuForm $ui
    $timer.Start(); $soon.Start()
    Set-ConsoleVisible $false
    try { [void]$form.ShowDialog() } finally { $timer.Dispose(); $soon.Dispose(); Set-ConsoleVisible $true }
}
