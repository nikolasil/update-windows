# Telling you about a run when you weren't watching it: a Windows Event Log entry for every run
# (WriteEventLog), a push notification to your phone (PushNotifyUrl, PushNotifyWhen), and a weekly
# digest of the past week (WeeklyDigest).
# Uses $Run (created in update.ps1) for Settings, Results and Notes.

$EventSource = 'UpdateWindows'

# Event IDs in the Application log, source "UpdateWindows":
#   1000 run finished, all OK          (Information)
#   1001 run finished with warnings    (Warning)
#   1002 run finished, a step failed   (Error)
#   1003 run cancelled before starting (Error)
function Write-RunEvent([int]$Id, [string]$Message) {
    if (-not $Run.Settings.WriteEventLog) { return }
    $type = switch ($Id) { 1000 { 'Information' } 1001 { 'Warning' } default { 'Error' } }
    try {
        # Registering the source needs admin rights, which a run has.
        if (-not [Diagnostics.EventLog]::SourceExists($EventSource)) { New-EventLog -LogName Application -Source $EventSource }
        Write-EventLog -LogName Application -Source $EventSource -EventId $Id -EntryType $type -Message $Message
    } catch {
        Write-Host "(Couldn't write to the event log: $_)"
    }
}

# One line per step: "winget apps: OK - 3 updated".
function Get-RunSummaryText {
    ($Run.Results.Keys | ForEach-Object {
        "${_}: $($Run.Results[$_])$(if ($Run.Notes[$_]) { " - $($Run.Notes[$_])" })"
    }) -join "`n"
}

# The web request for a push service, worked out from the URL:
#   Discord webhook   https://discord.com/api/webhooks/...
#   Slack webhook     https://hooks.slack.com/services/...
#   Telegram bot      https://api.telegram.org/bot<token>/sendMessage?chat_id=<your chat id>
#   anything else     plain-text POST with a Title header, as ntfy (https://ntfy.sh/<topic>) expects
function New-PushRequest([string]$Url, [string]$Title, [string]$Body) {
    $uri = [Uri]$Url
    $json = $null; $headers = @{}; $target = $Url
    if ($uri.Host -match '(^|\.)discord(app)?\.com$' -and $uri.AbsolutePath -like '/api/webhooks/*') {
        $json = @{ content = "**$Title**`n$Body" }
    } elseif ($uri.Host -eq 'hooks.slack.com') {
        $json = @{ text = "*$Title*`n$Body" }
    } elseif ($uri.Host -eq 'api.telegram.org') {
        $chat = if ($uri.Query -match '[?&]chat_id=([^&]+)') { [Uri]::UnescapeDataString($Matches[1]) }
        $json = @{ chat_id = $chat; text = "$Title`n$Body" }
        $target = $uri.GetLeftPart([UriPartial]::Path)
    } else {
        $headers.Title = $Title -replace '[^\x20-\x7E]', ''   # HTTP headers must be plain ASCII
    }
    if ($json) {
        @{ Uri = $target; ContentType = 'application/json; charset=utf-8'; Headers = $headers
           Body = [Text.Encoding]::UTF8.GetBytes(($json | ConvertTo-Json -Compress)) }
    } else {
        @{ Uri = $target; ContentType = 'text/plain; charset=utf-8'; Headers = $headers; Body = [Text.Encoding]::UTF8.GetBytes($Body) }
    }
}

# Whether a run with this outcome should be pushed: PushNotifyWhen = 'never', 'problems'
# (a failed step or a cancelled run) or 'always'.
function Test-PushWanted([bool]$Problem) {
    if (-not $Run.Settings.PushNotifyUrl) { return $false }
    if (Test-NotificationsQuiet) { return $false }   # QuietHours
    switch ("$($Run.Settings.PushNotifyWhen)".ToLower()) {
        'always'   { $true }
        'problems' { $Problem }
        default    { $false }
    }
}

function Send-PushNotification([string]$Title, [string]$Body) {
    try {
        Enable-Tls12
        $r = New-PushRequest $Run.Settings.PushNotifyUrl $Title $Body
        Invoke-RestMethod -Method Post -Uri $r.Uri -ContentType $r.ContentType -Headers $r.Headers -Body $r.Body -TimeoutSec 20 | Out-Null
        Write-Host 'Sent a push notification.'
    } catch {
        Write-Host "(Couldn't send the push notification: $($_.Exception.Message))"
    }
}

# A notification, and a push notification when PushNotifyUrl is set, about a health score that fell
# ($Drop from Get-HealthDrop). A click opens the menu at Home. Not in QuietHours.
function Send-HealthDropAlert($Drop) {
    if (-not $Drop -or (Test-NotificationsQuiet)) { return }
    $title = "PC health down to $($Drop.To)/100"
    $body = "From $($Drop.From) at the run of $($Drop.When).$(if ($Drop.Lost.Count) { "`n" + ($Drop.Lost -join "`n") })"
    Show-Toast $title $body 'update-windows:dashboard' 'Open Update Windows'
    if ($Run.Settings.PushNotifyUrl) { Send-PushNotification "${env:COMPUTERNAME}: $title" $body }
}

# Event log entry + push notification for a finished run.
function Send-RunAlerts([hashtable]$Info) {
    $failed = @(Get-FailedSteps)
    $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
    $text = Get-RunSummaryText
    if ($Info.Restart) { $text += "`nRestart required." }
    if ($Info.ReportPath) { $text += "`nReport: $($Info.ReportPath)" }
    $id = if ($failed.Count) { 1002 } elseif ($warned.Count) { 1001 } else { 1000 }
    Write-RunEvent $id $text

    if (Test-PushWanted ([bool]$failed.Count)) {
        $title = "$env:COMPUTERNAME updates: $(if ($failed.Count) { "$($failed.Count) failed" } elseif ($Run.Stopped) { 'stopped' } else { 'done' })"
        $body = if ($failed.Count) { ($failed | ForEach-Object { "${_}: $($Run.Results[$_])" }) -join "`n" } elseif ($Run.Stopped) { Get-StoppedText } else { "$($Run.Results.Count) steps OK." }
        if ($warned.Count) { $body += "`nWarnings: $($warned -join ', ')" }
        if ($Info.Restart) { $body += "`nRestart required." }
        Send-PushNotification $title $body
    }
}

# Event log entry + push notification for a run cancelled by the checks before it.
function Send-CancelAlerts([string[]]$Problems) {
    Write-RunEvent 1003 ("Run cancelled:`n" + ($Problems -join "`n"))
    if (Test-PushWanted $true) { Send-PushNotification "$env:COMPUTERNAME updates: not started" ($Problems -join "`n") }
}

# A run that an error ended: what did run goes in the history, and it's told as a failed one is. $ScriptPath: update.ps1.
function Save-BrokenRun([string]$Message, [string]$ScriptPath) {
    $said = "Something went wrong, and the run ended early: $Message"
    foreach ($do in @(
        { if ($Run.Results.Count -and -not $Run.Recorded) { Add-RunHistory } }
        { Write-RunEvent 1003 $said }
        { if ($Run.Settings.Notifications) { Show-Toast 'Updates ended early' $said } }
        { if (Test-PushWanted $true) { Send-PushNotification "$env:COMPUTERNAME updates: ended early" $said } }
        { Request-MorningSummary (New-BrokenSummary $said) $null $ScriptPath }
    )) { try { [void](& $do) } catch { Write-Host "$_" } }
}
function New-BrokenSummary([string]$Said) {
    @{ Title = "Updates ($($Run.Started.ToString('ddd HH:mm', [Globalization.CultureInfo]::InvariantCulture))) ended early"; News = $true
       Lines = @("FAILED  $Said", "$($Run.Results.Count) steps had run by then. Run the updates again; if it keeps happening, Check this setup may say why.") }
}

# ----- Weekly digest (WeeklyDigest) -----

# Whether a digest is due: on the first run on or after WeeklyDigest's day each week. $Last: when
# the last one went out ($null: never - then the first one waits for that day to come round).
function Test-DigestDue([string]$Day, $Last, [datetime]$Now = (Get-Date)) {
    $index = [array]::IndexOf([string[]][Enum]::GetNames([DayOfWeek]), $Day)
    if ($index -lt 0 -or $null -eq $Last) { return $false }
    $lastDay = $Now.Date.AddDays(-((7 + [int]$Now.DayOfWeek - $index) % 7))   # that day this week, or before
    ([datetime]$Last).Date -lt $lastDay
}

# The past week in a few lines: @{ Title; Lines }, or $null when there were no runs.
function New-WeeklyDigest([datetime]$Now = (Get-Date)) {
    $from = Format-RunTime $Now.AddDays(-7)
    $runs = @(Get-RunHistory | Where-Object { $_.Run -ge $from } | Group-Object Run)
    if (-not $runs.Count) { return $null }
    $lines = @()

    $failedRuns = @($runs | Where-Object { $_.Group | Where-Object { $_.Status -like 'FAILED*' } })
    $failedSteps = @($failedRuns | ForEach-Object { $_.Group | Where-Object { $_.Status -like 'FAILED*' } | ForEach-Object Step } | Select-Object -Unique)
    $lines += "Runs: $($runs.Count)$(if ($failedRuns.Count) { " ($($failedRuns.Count) with a failed step: $($failedSteps -join ', '))" } else { ' (all OK)' })"

    $trends = @(Get-TrendRows | Where-Object { $_.Run -ge $from })
    $sum = { param($m) ($trends | Where-Object Measure -eq $m | ForEach-Object { [double]$_.Value } | Measure-Object -Sum).Sum }
    if ($trends | Where-Object Measure -eq 'Apps updated') { $lines += "Apps updated: $(& $sum 'Apps updated')" }

    $space = @(Get-DiskSpaceRows | Where-Object { "$($_.FreeGB)" -match '^\d+(\.\d+)?$' })
    $drives = @($space | Group-Object Drive | Sort-Object { $_.Name -ne $env:SystemDrive }, Name | ForEach-Object {
        $rows = @($_.Group | Sort-Object Run)
        $latest = $rows[-1]
        $start = @($rows | Where-Object { $_.Run -lt $from })
        $start = if ($start.Count) { $start[-1] } else { $rows[0] }   # the last row before the week, or its first
        $diff = [math]::Round([double]$latest.FreeGB - [double]$start.FreeGB, 1)
        "$(Get-DriveTitle $latest) $([math]::Round([double]$latest.FreeGB)) GB ($(if ($diff -ge 0) { '+' })$diff)"
    })
    if ($drives.Count) { $lines += "Free space: $($drives -join ', ')" }

    if ($trends | Where-Object Measure -in 'Blue screens', 'App crashes', 'App hangs', 'Unexpected shutdowns') {
        $lines += "Crashes: $(& $sum 'Blue screens') blue screens, $(& $sum 'Unexpected shutdowns') unexpected shutdowns, " +
                  "$(& $sum 'App crashes') app crashes, $(& $sum 'App hangs') app hangs"
    }
    $boot = @($trends | Where-Object Measure -eq 'Startup seconds' | ForEach-Object { [double]$_.Value })
    if ($boot.Count) { $lines += "Startup: $([math]::Round(($boot | Measure-Object -Average).Average)) s on average" }

    $title = "$env:COMPUTERNAME - the week in updates ($($Now.AddDays(-7).ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture)) - $($Now.ToString('MMM d', [Globalization.CultureInfo]::InvariantCulture)))"
    @{ Title = $title; Lines = $lines }
}

# Sends the weekly digest when it's due: a Windows notification (Notifications; click it for
# History.html) and a push notification (when PushNotifyUrl is set). Returns the digest when the quiet hours
# held the notification back, for the morning summary.
function Send-WeeklyDigest([datetime]$Now = (Get-Date)) {
    $day = "$($Run.Settings.WeeklyDigest)"
    if ($day -eq 'never') { return }
    $statePath = Join-Path $Run.LogRoot 'state\weekly-digest.txt'
    $last = if (Test-Path -LiteralPath $statePath) { (Get-Content -LiteralPath $statePath -TotalCount 1) -as [datetime] } else { $null }
    $save = { New-Item -ItemType Directory -Force -Path (Split-Path $statePath) | Out-Null; Set-Content -LiteralPath $statePath -Value ($Now.ToString('s')) -Encoding UTF8 }
    if ($null -eq $last) { & $save; return }   # start counting from now
    if (-not (Test-DigestDue $day $last $Now)) { return }
    $digest = New-WeeklyDigest $Now
    if ($digest) {
        Write-Host ''
        Write-Host $digest.Title -ForegroundColor Cyan
        $digest.Lines | ForEach-Object { Write-Host "  $_" }
        if ($Run.Settings.Notifications) { Show-Toast $digest.Title ($digest.Lines -join "`n") (Join-Path $Run.LogRoot 'History.html') }
        if ($Run.Settings.PushNotifyUrl) { [void](Send-PushNotification $digest.Title ($digest.Lines -join "`n")) }
    }
    & $save
    if ($digest -and $Run.Settings.Notifications -and (Test-NotificationsQuiet)) { $digest }
}
