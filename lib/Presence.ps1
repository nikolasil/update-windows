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

# How many of Windows' own updates this run installed: they are in none of the lists of apps.
function Get-WindowsUpdateCount { if ("$($Run.Notes['Windows Update'])" -match '^(\d+) installed') { [int]$Matches[1] } else { 0 } }
# The same for the parts of the Android developer kit.
function Get-AndroidUpdateCount { if ("$($Run.Notes['Android SDK'])" -match '^(\d+) updated') { [int]$Matches[1] } else { 0 } }

# What a run did, in a sentence: "3 apps and 2 Windows updates were installed, in 4 minutes."
function Get-RunResultText([hashtable]$Info) {
    $apps = @($Info.Changes | Where-Object { $_ }).Count   # (none when the lists of apps are off)
    $what = @(if ($apps) { Format-Count $apps 'app' }
              if (Get-WindowsUpdateCount) { Format-Count (Get-WindowsUpdateCount) 'Windows update' }
              if (Get-AndroidUpdateCount) { Format-Count (Get-AndroidUpdateCount) 'Android part' })
    $took = Format-Count ([math]::Max(1, [math]::Round(((Get-Date) - $Run.Started).TotalMinutes))) 'minute'
    if ($what.Count) { "Updated in ${took}: $($what -join ' and ')." } else { "Nothing new to install; it took $took." }
}

# What to tell about this run: @{ Title; Lines; News } (News: something changed or went wrong).
# $Problems: why the run was cancelled, for a run that didn't start.
function New-MorningSummary([hashtable]$Info, [string[]]$Problems) {
    $when = $Run.Started.ToString('ddd HH:mm')
    if ($Problems) {
        return @{ Title = "Updates didn't run ($when)"; Lines = @($Problems) + 'Nothing was updated. The next scheduled run tries again, or press Update everything in the menu.'; News = $true }
    }
    $failed = @(Get-FailedSteps)
    $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
    $changes = @($Info.Changes | Where-Object { $_ })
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
    $windows = Get-WindowsUpdateCount
    if ($windows) { $lines += "Windows Update: $windows installed" }
    $android = Get-AndroidUpdateCount
    if ($android) { $lines += "Android SDK: $($Run.Notes['Android SDK'])" }
    $looks = $warned.Count + @($Info.Warnings | Where-Object { $_ }).Count
    $title = if ($Run.Stopped) { "Updates stopped ($when)" }
             elseif ($failed.Count) { "Updates ($when): $(Format-Count $failed.Count 'step') failed" }
             elseif ($changes.Count) { "Updates ($when): $(Format-Count $changes.Count 'app') updated" }
             elseif ($windows) { "Updates ($when): $(Format-Count $windows 'Windows update') installed$(if ($Info.Restart) { ', restart to finish' })" }
             elseif ($android) { "Updates ($when): $(Format-Count $android 'Android part') updated" }
             elseif ($Info.Restart) { "Updates ($when): the PC needs a restart" }
             elseif ($looks) { "Updates ($when): nothing new, $(if ($looks -eq 1) { '1 thing needs' } else { "$looks things need" }) a look" }
             else { "Updates ($when): everything was already up to date" }
    if (-not $lines.Count) { $lines = @("All $($Run.Results.Count) steps OK.") }
    @{ Title = $title; Lines = $lines; News = [bool]($failed.Count -or $warned.Count -or @($Info.Warnings).Count -or $Info.Restart -or $changes.Count -or $windows -or $android) }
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
    Save-StateFile (Get-MorningSummaryPath) (ConvertTo-Json @{ Run = $Run.Started.ToString('o'); Title = $Summary.Title; Lines = @($Summary.Lines); ReportPath = $ReportPath })
    # "Update Windows.exe" waits with little memory (launcher\MorningSummary.cs). Started from here it's the same account, and
    # administrator as the run is.
    $root = Split-Path $ScriptPath
    $exe = Join-Path $root $LauncherName
    if (Test-TrayProgram $exe) { Start-Process $exe -ArgumentList '-MorningSummary' -WorkingDirectory $root }
    else { Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -MorningSummary" }
    Write-Host 'The results will be shown again when someone is back at the PC.'
}
