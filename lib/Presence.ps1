# Whether someone is using the PC: scheduled runs wait while it's in use (WaitWhileInUse), and the
# morning summary (MorningSummary) waits until someone is back.

function Initialize-PresenceApi {
    if ('Win32.Presence' -as [type]) { return }
    Add-Type -Namespace Win32 -Name Presence -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
[DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
[DllImport("kernel32.dll")] public static extern uint GetTickCount();
[DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int pquns);
'@
}

# Minutes since the keyboard or mouse was last used, or $null if Windows won't say.
function Get-IdleMinutes {
    try {
        Initialize-PresenceApi
        $info = New-Object Win32.Presence+LASTINPUTINFO
        $info.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($info)
        if (-not [Win32.Presence]::GetLastInputInfo([ref]$info)) { return $null }
        $ms = [double][Win32.Presence]::GetTickCount() - [double]$info.dwTime
        if ($ms -lt 0) { $ms += [math]::Pow(2, 32) }   # the tick counter wraps every 49.7 days
        $ms / 60000
    } catch { $null }
}

# Windows' "should I disturb the user" state: 2 = a full-screen app, 3 = a full-screen game
# (Direct3D), 4 = presentation mode; others mean nothing is in the way. $null if unknown.
function Get-UserNotificationState {
    try {
        Initialize-PresenceApi
        $state = 0
        if ([Win32.Presence]::SHQueryUserNotificationState([ref]$state) -eq 0) { $state } else { $null }
    } catch { $null }
}

# The app using the microphone or camera right now (e.g. during a call), or $null. Windows records
# each app's last use; one that started and hasn't stopped is using it now.
function Get-AppUsingMicOrCamera {
    foreach ($device in 'microphone', 'webcam') {
        $root = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$device"
        $keys = @(Get-ChildItem $root -ErrorAction SilentlyContinue) + @(Get-ChildItem "$root\NonPackaged" -ErrorAction SilentlyContinue)
        foreach ($k in $keys) {
            $p = Get-ItemProperty $k.PSPath -ErrorAction SilentlyContinue
            if ($p -and $p.LastUsedTimeStart -gt 0 -and $p.LastUsedTimeStop -eq 0) {
                # NonPackaged keys are paths with # for \ ("C:#Program Files#...#Teams.exe").
                return (($k.PSChildName -split '#')[-1] -replace '_[a-z0-9]{13}$', '')
            }
        }
    }
    $null
}

# Why the PC counts as in use right now, or $null when it doesn't.
function Get-PCInUseReason([int]$IdleMinutes = 10) {
    $idle = Get-IdleMinutes
    if ($null -ne $idle -and $idle -lt $IdleMinutes) { return "the keyboard or mouse was used $([math]::Floor($idle)) min ago" }
    if ((Get-UserNotificationState) -in 2, 3, 4) { return 'a full-screen app, game or presentation is running' }
    $app = Get-AppUsingMicOrCamera
    if ($app) { return "the microphone or camera is in use ($app)" }
    $null
}

# For scheduled runs (WaitWhileInUse): waits while the PC is in use, checking every minute, for up
# to WaitWhileInUseMinutes. Returns the minutes it waited.
function Wait-WhilePCInUse([hashtable]$Settings) {
    $max = [int]$Settings.WaitWhileInUseMinutes
    $start = Get-Date
    $said = $null
    while ($reason = Get-PCInUseReason) {
        if (Test-StopRequested) { break }
        $waited = ((Get-Date) - $start).TotalMinutes
        if ($waited -ge $max) {
            Write-Host "Still in use after $max min ($reason) - starting anyway." -ForegroundColor Yellow
            break
        }
        if ($reason -ne $said) { Write-Host "Waiting - the PC is in use: $reason." ; $said = $reason }
        [void](Wait-UnlessStopped 60)
    }
    $mins = [math]::Round(((Get-Date) - $start).TotalMinutes)
    if ($said -and $mins -lt $max -and -not (Test-StopRequested)) { Write-Host "The PC is free - starting after $mins min." }
    $mins
}

# ----- Morning summary -----

function Get-MorningSummaryPath { Join-Path $Run.LogRoot 'state\morning-summary.json' }

# What to tell about this run: @{ Title; Lines; News } (News: something changed or went wrong).
# $Problems: why the run was cancelled, for a run that didn't start.
function New-MorningSummary([hashtable]$Info, [string[]]$Problems) {
    $when = $Run.Started.ToString('ddd HH:mm')
    if ($Problems) {
        return @{ Title = "Updates didn't run ($when)"; Lines = @($Problems) + 'Nothing was updated. The next scheduled run tries again, or press Update everything in the menu.'; News = $true }
    }
    $failed = @(Get-FailedSteps)
    $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
    $changes = @($Info.Changes)
    $lines = @(if ($Run.Stopped) { Get-StoppedText })
    foreach ($s in $failed) { $lines += "FAILED  ${s}: $($Run.Results[$s])" }
    foreach ($s in $warned) { $lines += "Warning  ${s}$(if ($Run.Notes[$s]) { ": $($Run.Notes[$s])" })" }
    foreach ($w in @($Info.Warnings)) { $lines += "Warning  $w" }
    if ($Info.Restart) { $lines += 'Restart the PC to finish installing the updates.' }
    if ($changes.Count) {
        $lines += ''
        $lines += "Updated ($($changes.Count)):"
        foreach ($c in ($changes | Select-Object -First 15)) {
            $lines += "  $($c.Name): $(if ($c.Before) { $c.Before } else { 'new' }) -> $(if ($c.After) { $c.After } else { 'removed' })"
        }
        if ($changes.Count -gt 15) { $lines += "  ... and $($changes.Count - 15) more (see the report)." }
    }
    $title = if ($Run.Stopped) { "Updates stopped ($when)" }
             elseif ($failed.Count) { "Updates ($when): $(Format-Count $failed.Count 'step') failed" }
             elseif ($changes.Count) { "Updates ($when): $(Format-Count $changes.Count 'app') updated" }
             else { "Updates ($when): everything was already up to date" }
    if (-not $lines.Count) { $lines = @("All $($Run.Results.Count) steps OK.") }
    @{ Title = $title; Lines = $lines; News = [bool]($failed.Count -or $warned.Count -or @($Info.Warnings).Count -or $Info.Restart -or $changes.Count) }
}

# Whether MorningSummary ('changes', 'always', 'never') wants this summary shown.
function Test-MorningSummaryWanted([string]$Mode, [hashtable]$Summary) {
    switch ($Mode) { 'always' { $true } 'changes' { [bool]$Summary.News } default { $false } }
}

# After a scheduled run: if nobody is at the PC and the summary is wanted, saves it and starts what shows it once
# someone is back: "Update Windows.exe" -MorningSummary, or without that program a hidden update.ps1 -MorningSummary.
function Request-MorningSummary([hashtable]$Summary, [string]$ReportPath, [string]$ScriptPath) {
    if (-not $Run.Unattended -or -not (Test-MorningSummaryWanted "$($Run.Settings.MorningSummary)" $Summary)) { return }
    # Someone is here and saw the notification - unless it was held back for the quiet hours.
    $idle = Get-IdleMinutes
    if ($null -ne $idle -and $idle -lt 10 -and -not (Test-NotificationsQuiet)) { return }
    $path = Get-MorningSummaryPath
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    @{ Run = $Run.Started.ToString('o'); Title = $Summary.Title; Lines = @($Summary.Lines); ReportPath = $ReportPath } |
        ConvertTo-Json | Set-Content -LiteralPath $path -Encoding UTF8
    # "Update Windows.exe" waits with little memory (launcher\MorningSummary.cs). Started from here it's the same account, and
    # administrator as the run is.
    $root = Split-Path $ScriptPath
    $exe = Join-Path $root $LauncherName
    if (Test-TrayProgram $exe) { Start-Process $exe -ArgumentList '-MorningSummary' -WorkingDirectory $root }
    else { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -MorningSummary" }
    Write-Host 'The results will be shown again when someone is back at the PC.'
}

# update.ps1 -MorningSummary: waits (up to 8 days: longer than from one weekly run to the next) until the keyboard or mouse is used, then shows
# the saved summary - unless a newer run replaced it meanwhile (its own waiter shows that one).
function Show-MorningSummaryWhenBack([int]$CheckSeconds = 20) {
    $path = Get-MorningSummaryPath
    if (-not (Test-Path -LiteralPath $path)) { return }
    $id = (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json).Run
    $began = Get-Date
    $until = $began.AddDays(8)
    while ((Get-Date) -lt $until) {
        $idle = Get-IdleMinutes
        # A newer run has its own waiter: no need for two.
        $now = try { (Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json).Run } catch { $null }
        if ($now -ne $id) { return }
        # Not in the quiet hours, even if the PC is used then.
        # Nor on top of a game, a presentation or a call. (A microphone can stay marked as used for good after a crash:
        # that counts for two hours.)
        if ($null -ne $idle -and $idle -lt 1 -and -not (Test-QuietHours "$($Run.Settings.QuietHours)") -and (Get-UserNotificationState) -notin 2, 3, 4 -and
            -not (((Get-Date) - $began).TotalHours -lt 2 -and (Get-AppUsingMicOrCamera))) { break }
        Start-Sleep -Seconds $CheckSeconds
    }
    if (-not (Test-Path -LiteralPath $path)) { return }
    $saved = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if ($saved.Run -ne $id -or (Get-Date) -ge $until) { return }
    Remove-Item -LiteralPath $path -Force
    Show-MorningSummaryWindow $saved.Title @($saved.Lines) $saved.ReportPath
}

# The morning summary: @{ Window; Head; Lines (a panel, one row per line); OpenButton ($null without a
# report); CloseButton }. $Lines: as New-MorningSummary makes them ('FAILED  step: why', 'Warning  ...',
# '' before 'Updated (3):', and '  name: 1.0 -> 1.1').
function New-MorningSummaryWindow([string]$Title, [string[]]$Lines, [string]$ReportPath, [switch]$Dark = (Test-DarkMode)) {
    $ui = New-UiWindow -Title 'Update Windows' -Width 600 -Fixed -Dark:$Dark -Xaml @'
<Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
  <Border Background="{DynamicResource Card}"><DockPanel Margin="24,20,8,20">
    <TextBlock x:Name="Head" DockPanel.Dock="Top" FontSize="20" FontWeight="SemiBold" LineHeight="26" TextWrapping="Wrap" Margin="0,-3,16,4"/>
    <TextBlock x:Name="Lead" DockPanel.Dock="Top" Margin="0,0,16,14"/>
    <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="420"><StackPanel x:Name="Lines" Margin="0,0,16,0"/></ScrollViewer>
  </DockPanel></Border>
  <Border Grid.Row="1" Style="{StaticResource BarBorder}"><StackPanel x:Name="Bar" Orientation="Horizontal" HorizontalAlignment="Right" Margin="24,16"/></Border>
</Grid>
'@
    foreach ($n in 'Head', 'Lead', 'Lines', 'Bar') { $ui[$n] = $ui.Window.FindName($n) }
    $ui.Head.Text = $Title
    $ui.Lead.Style = Get-UiStyle 'Caption'
    $ui.Lead.Text = $(if ($Title -notlike "Updates didn't run*") { 'This is what the scheduled run did. ' }) + $(if (@($Lines | Where-Object { $_ -like 'FAILED *' }).Count) { 'The next run tries again what failed; the report says why it did. ' }) +
                    'The settings (Morning summary) can turn this message off.'
    foreach ($line in $Lines) {
        $kind = if ($line -match '^FAILED\s+(.+)$') { 0xEA39, 'Bad' } elseif ($line -match '^Warning\s+(.+)$') { 0xE7BA, 'Warning' } elseif ($line -match '^(Restart the PC .+)$') { 0xE777, 'Accent' }
        $words = if ($kind) { $Matches[1] -creplace ': FAILED\b', ': failed' } else { "$line".Trim() }
        # '  Git: 1.0 -> 1.1', and 'new' or 'removed' for one of them.
        if (-not $kind -and $line -match '^\s+\S') { $words = $words -replace ': new -> (.+)$', ' $1 (new)' -replace ': (.+) -> removed$', ' $1 (removed)' -replace ' -> ', " $([char]0x2192) " }
        $text = New-UiText $words
        $text.TextWrapping = 'Wrap'; $text.LineHeight = 20
        if ($kind) {
            $row = New-Object Windows.Controls.DockPanel
            $row.Margin = '0,0,0,6'
            $mark = New-UiText ([string][char]$kind[0]) 'Icon' $kind[1]
            $mark.VerticalAlignment = 'Top'; $mark.Margin = '0,2,12,0'
            # The icon alone says nothing to a screen reader.
            [Windows.Automation.AutomationProperties]::SetName($text, "$(if ($kind[1] -eq 'Bad') { 'Failed: ' } elseif ($kind[1] -eq 'Warning') { 'Warning: ' })$($text.Text)")
            [void]$row.Children.Add($mark); [void]$row.Children.Add($text)
            [void]$ui.Lines.Children.Add($row)
        } else {
            if ($line -match '^\s+\S') { Set-UiColor $text 'Foreground' 'Text2' }
            elseif ($line -match '^Updated \(') { $text.FontWeight = 'SemiBold'; $text.Margin = '0,6,0,4' }
            elseif (-not $line) { continue }
            [void]$ui.Lines.Children.Add($text)
        }
    }
    if ($ReportPath -and (Test-Path -LiteralPath $ReportPath)) {
        $ui.OpenButton = New-UiButton 'Open the report' 'AccentButton'
        $ui.OpenButton.Tag = $ReportPath
        Add-UiHandler $ui.OpenButton 'Click' { param($Source) Open-Report $Source.Tag; (Get-UiRoot $Source).Window.Close() } 'Morning summary'
        [void]$ui.Bar.Children.Add($ui.OpenButton)
    }
    $ui.CloseButton = New-UiButton 'Close'
    $ui.CloseButton.IsCancel = $true; $ui.CloseButton.MinWidth = 88; $ui.CloseButton.Margin = '8,0,0,0'
    [void]$ui.Bar.Children.Add($ui.CloseButton)
    $ui.CopyText = (@($Title, '') + $Lines) -join "`r`n"
    Add-UiCopyKey $ui
    $ui
}

function Show-MorningSummaryWindow([string]$Title, [string[]]$Lines, [string]$ReportPath) {
    $ui = New-MorningSummaryWindow $Title $Lines $ReportPath
    $ui.Window.Topmost = $true
    [void](Show-UiWindow $ui)
}
