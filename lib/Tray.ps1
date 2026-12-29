# The tray icon (tray.cmd, update.ps1 -Tray): a dot by the clock showing how the last run went -
# green all OK, yellow warnings, red a step failed, blue a run is going on, grey no runs yet - with
# a right-click menu to start a run, open the report, the history, the menu or the settings.
# Shortcuts (menu.cmd, options 9 and 0): "Update Windows" on the desktop, and the tray icon at sign-in.

$TrayShortcutName = 'Update Windows tray.lnk'
$DesktopShortcutName = 'Update Windows.lnk'

# True while an update run is going on (it holds the lock from Enter-SingleRun in lib\Session.ps1).
function Test-RunInProgress([string]$LockName = 'Global\UpdateWindowsScript') {
    $m = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting($LockName, [ref]$m)) { $m.Dispose(); return $true }
        $false
    } catch [UnauthorizedAccessException] {
        $true   # it exists, made by the run as administrator
    } catch { $false }
}

# What the icon shows: @{ Color = 'green' | 'yellow' | 'red' | 'blue' | 'gray'; Text (the tooltip) }.
# $Progress: the run's progress (Get-RunProgress), for the tooltip while it goes on.
# $Health: the last health score (0-100), shown after how the run went.
function Get-TrayStatus($History, [bool]$Running, $Progress = $null, $Health = $null) {
    if ($Running) {
        if (-not $Progress) { return @{ Color = 'blue'; Text = 'Update Windows: a run is going on...' } }
        $text = "Update Windows: running`nStep $($Progress.Number) of $($Progress.Total)`n$($Progress.Step)"
        return @{ Color = 'blue'; Text = $(if ($text.Length -gt 63) { $text.Substring(0, 63) } else { $text }) }
    }
    $rows = @($History)
    if (-not $rows.Count) { return @{ Color = 'gray'; Text = 'Update Windows: no runs yet' } }
    $last = ($rows | Sort-Object Run | Select-Object -Last 1).Run
    $steps = @($rows | Where-Object { $_.Run -eq $last })
    $failed = @($steps | Where-Object { $_.Status -like 'FAILED*' })
    $warned = @($steps | Where-Object { $_.Status -like '*warnings*' })
    $color = if ($failed.Count) { 'red' } elseif ($warned.Count) { 'yellow' } else { 'green' }
    $what = if ($failed.Count) { "$($failed.Count) failed" } elseif ($warned.Count) { "$($warned.Count) with warnings" } else { 'all OK' }
    # A tray tooltip holds at most 63 characters.
    # With the health score it's the first line (there's no room for both).
    $text = "$(if ($null -ne $Health) { "PC health $Health/100" } else { 'Update Windows' })`nLast run $last`n$what"
    @{ Color = $color; Text = $(if ($text.Length -gt 63) { $text.Substring(0, 63) } else { $text }) }
}

# A 16x16 icon: a filled dot in the status colour.
function New-StatusIcon([string]$Color) {
    $c = switch ($Color) {
        'green' { [Drawing.Color]::FromArgb(26, 127, 55) } 'yellow' { [Drawing.Color]::FromArgb(212, 160, 23) }
        'red' { [Drawing.Color]::FromArgb(209, 36, 47) } 'blue' { [Drawing.Color]::FromArgb(9, 105, 218) }
        default { [Drawing.Color]::Gray }
    }
    $bmp = New-Object Drawing.Bitmap 16, 16
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $brush = New-Object Drawing.SolidBrush $c
    $g.FillEllipse($brush, 1, 1, 14, 14)
    $g.DrawEllipse([Drawing.Pens]::White, 1, 1, 13, 13)
    $brush.Dispose(); $g.Dispose()
    [Drawing.Icon]::FromHandle($bmp.GetHicon())
}

# The menu windows the tray icon's Open menu offers: Label, Action (as in Get-MenuItems).
function Get-TrayWindows {
    @(
        @{ Label = 'Biggest files'; Action = 'Biggest' }
        @{ Label = 'Duplicate files'; Action = 'Duplicates' }
        @{ Label = 'Unused apps'; Action = 'UnusedApps' }
        @{ Label = 'What starts with Windows'; Action = 'Startup' }
        @{ Label = 'Old driver versions'; Action = 'OldDrivers' }
        @{ Label = 'All reports'; Action = 'AllReports' }
        @{ Label = "A step's log"; Action = 'Logs' }
        @{ Label = 'Restore points'; Action = 'RestorePoints' }
    ) | ForEach-Object { [pscustomobject]$_ }
}

function Show-TrayIcon([string]$Root) {
    # One tray icon at a time.
    $single = New-Object Threading.Mutex($false, 'Local\UpdateWindowsTray')
    if (-not $single.WaitOne(0)) { return }
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()

    $tray = New-Object Windows.Forms.NotifyIcon
    $menu = New-Object Windows.Forms.ContextMenuStrip
    $open = {
        param([string]$Path, [string]$Missing)
        if ($Path -and (Test-Path -LiteralPath $Path)) { Start-Process $Path }
        else { $tray.ShowBalloonTip(3000, 'Update Windows', $Missing, 'Info') }
    }
    $add = {
        param([string]$Text, [scriptblock]$Do)
        $item = $menu.Items.Add($Text)
        $item.add_Click($Do)
        $item
    }
    $first = & $add 'Open the last report' { & $open (Get-LastReportPath $Run.LogRoot) 'No reports yet.' }
    $first.Font = New-Object Drawing.Font($first.Font, [Drawing.FontStyle]::Bold)
    [void](& $add 'Dashboard' { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'update.ps1')`"", '-Window', 'Dashboard' })
    [void](& $add 'Open the history' { & $open (Join-Path $Run.LogRoot 'History.html') 'No runs recorded yet.' })
    [void]$menu.Items.Add('-')
    [void](& $add 'Update now' { Start-Process (Join-Path $Root 'update.cmd') })
    [void](& $add 'Check what would update' { Start-Process (Join-Path $Root 'update.cmd') -ArgumentList '-Check' })
    $stopItem = & $add 'Stop the run' {
        $q = 'Stop the run? The step running now is stopped, and the steps after it are not run.'
        if ((Show-Message @($q, 'Update Windows', 'YesNo', 'Warning')) -eq 'Yes') { Request-RunStop $Run.LogRoot }
    }
    [void](& $add 'Menu' { Start-Process (Join-Path $Root 'menu.cmd') })
    # The menu's windows by themselves (update.ps1 -Window; it asks for admin rights like the menu).
    $windows = $menu.Items.Add('Open')
    foreach ($w in Get-TrayWindows) {
        $sub = $windows.DropDownItems.Add($w.Label)
        $sub.Tag = $w.Action
        $sub.add_Click({ param($s) Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'update.ps1')`"", '-Window', $s.Tag })
    }
    [void](& $add 'Settings' { Start-Process (Join-Path $Root 'settings.cmd') })
    [void]$menu.Items.Add('-')
    [void](& $add 'Close the tray icon' { $tray.Visible = $false; [Windows.Forms.Application]::Exit() })
    $tray.ContextMenuStrip = $menu
    $menu.add_Opening({ Set-MenuTheme $menu })   # dark or light, as Windows is now
    $tray.add_DoubleClick({ & $open (Get-LastReportPath $Run.LogRoot) 'No reports yet.' })

    # Refresh every 20 seconds; the icon only changes when the status does.
    # (A hashtable, because the timer's handler can't assign this function's variables.)
    $shown = @{ Color = $null }
    $refresh = {
        $running = Test-RunInProgress
        $health = Get-SavedHealthScore $Run.LogRoot
        $status = Get-TrayStatus (Get-RunHistory) $running $(if ($running) { Get-RunProgress $Run.LogRoot }) $(if ($health) { $health.Score })
        $stopItem.Enabled = $running
        if ($status.Color -ne $shown.Color) {
            $old = $tray.Icon
            $tray.Icon = New-StatusIcon $status.Color
            if ($old) { $old.Dispose() }
            $shown.Color = $status.Color
        }
        $tray.Text = $status.Text
    }
    . $refresh
    $tray.Visible = $true
    $timer = New-Object Windows.Forms.Timer
    $timer.Interval = 20000
    $timer.add_Tick({ try { . $refresh } catch { Write-WindowError 'Tray icon' $_ } })
    $timer.Start()
    try { [Windows.Forms.Application]::Run() }
    finally { $timer.Dispose(); $tray.Dispose(); $single.ReleaseMutex() }
}

# ----- Shortcuts -----

function Get-ShortcutPaths {
    @{
        Desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) $DesktopShortcutName
        Tray    = Join-Path ([Environment]::GetFolderPath('Startup')) $TrayShortcutName
    }
}

# Whether a shortcut is there: 'Desktop' (the menu, on the desktop) or 'Tray' (the tray icon at sign-in).
function Test-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which) { Test-Path -LiteralPath (Get-ShortcutPaths)[$Which] }

# Adds (or with -Remove, removes) one shortcut: 'Desktop' opens the menu; 'Tray' starts the tray icon
# when you sign in, and adding it starts the tray icon now too.
function Set-Shortcut([ValidateSet('Desktop', 'Tray')][string]$Which, [string]$Root, [switch]$Remove) {
    $path = (Get-ShortcutPaths)[$Which]
    $what = if ($Which -eq 'Desktop') { "the 'Update Windows' shortcut on the desktop" } else { 'the tray icon at sign-in' }
    if ($Remove) {
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        Write-Host "Removed $what.$(if ($Which -eq 'Tray') { ' To close the one running now, right-click it > Close the tray icon.' })" -ForegroundColor Green
        return
    }
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
    $lnk.WorkingDirectory = $Root
    $lnk.IconLocation = "$env:SystemRoot\System32\imageres.dll,229"
    if ($Which -eq 'Desktop') {
        $lnk.TargetPath = Join-Path $Root 'menu.cmd'
        $lnk.Description = 'Update Windows: update everything, check, reports, settings'
    } else {
        $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        $lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$(Join-Path $Root 'update.ps1')`" -Tray"
        $lnk.WindowStyle = 7   # minimized
        $lnk.Description = 'Update Windows tray icon'
    }
    $lnk.Save()
    if ($Which -eq 'Tray') { Start-Process $path }   # only one tray icon runs, so this is safe if it's already there
    Write-Host "Added $what.$(if ($Which -eq 'Tray') { " It's running now." })" -ForegroundColor Green
}
