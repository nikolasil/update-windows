# The menu (menu.cmd, update.ps1 -Menu): one place to start everything. It runs as administrator,
# so the runs it starts happen in the same window, and comes back when each one is done.

# The menu's entries: key, label, and what to do - Args for update.ps1, or an Action name.
function Get-MenuItems([bool]$Scheduled, [bool]$Shortcuts) {
    @(
        @{ Key = '1'; Label = 'Update everything';            Args = @() }
        @{ Key = '2'; Label = 'Check what would update';      Args = @('-Check') }
        @{ Key = '3'; Label = 'Update only some steps...';    Action = 'Only' }
        @{ Key = '4'; Label = 'Show the steps';               Args = @('-List') }
        @{ Key = '5'; Label = 'Open the last report';         Action = 'Report' }
        @{ Key = '6'; Label = 'Open the history of all runs'; Action = 'History' }
        @{ Key = '7'; Label = 'Settings';                     Args = @('-Settings') }
        if ($Scheduled) { @{ Key = '8'; Label = 'Turn the scheduled runs off'; Args = @('-Unschedule') } }
        else            { @{ Key = '8'; Label = 'Turn the scheduled runs on';  Args = @('-Schedule') } }
        if ($Shortcuts) { @{ Key = '9'; Label = 'Remove the desktop shortcut and tray icon'; Action = 'NoShortcuts' } }
        else            { @{ Key = '9'; Label = 'Add a desktop shortcut and a tray icon';   Action = 'Shortcuts' } }
        @{ Key = 'Q'; Label = 'Quit';                         Action = 'Quit' }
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

function Show-Menu([string]$Root) {
    $script = Join-Path $Root 'update.ps1'
    # The loop has a label: a plain "continue" inside the switch below would only leave the switch
    # and carry on to start a run.
    :menu while ($true) {
        $scheduled = [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)
        $items = Get-MenuItems $scheduled (Test-ShortcutsOn)
        Clear-Host
        Write-Host 'Update Windows' -ForegroundColor Cyan
        Write-Host (Get-UpdateTaskStatus)
        Write-Host (Get-LastRunText (Get-RunHistory))
        Write-Host ''
        foreach ($i in $items) { Write-Host ("  {0}  {1}" -f $i.Key, $i.Label) }
        Write-Host ''
        $key = (Read-Host 'Choose').Trim().ToUpper()
        $item = $items | Where-Object { $_.Key -eq $key } | Select-Object -First 1
        if (-not $item) { continue menu }

        # Only an entry with Args (or "Update only" with words typed) starts update.ps1.
        $runArgs = if ($item.ContainsKey('Args')) { , @($item.Args) } else { $null }
        switch ($item.Action) {
            'Quit' { return }
            'Only' {
                $words = "$(Read-Host 'Words from the step names, separated by commas (e.g. winget,pip)')".Trim()
                if ($words) { $runArgs = , @('-Only', $words) }
            }
            'Report' {
                $report = Get-LastReportPath $Run.LogRoot
                if ($report) { Start-Process $report } else { Read-Host 'No reports yet. Press Enter' | Out-Null }
            }
            'Shortcuts' { Set-Shortcuts $Root; Read-Host 'Press Enter' | Out-Null }
            'NoShortcuts' { Set-Shortcuts $Root -Remove; Read-Host 'Press Enter' | Out-Null }
            'History' {
                $page = Join-Path $Run.LogRoot 'History.html'
                if (Test-Path -LiteralPath $page) { Start-Process $page } else { Read-Host 'No runs recorded yet. Press Enter' | Out-Null }
            }
        }
        if ($null -eq $runArgs) { continue menu }

        Write-Host ''
        Invoke-UpdateScript $script $runArgs
        if ('-List' -in $runArgs) { Read-Host 'Press Enter to go back to the menu' | Out-Null }
    }
}

# Runs update.ps1 in a separate PowerShell, so each run starts fresh; the menu is already admin,
# so it stays in this window.
function Invoke-UpdateScript([string]$Script, [string[]]$Arguments) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Script @Arguments
}
