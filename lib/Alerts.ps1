# Telling you about a run when you weren't watching it: a Windows Event Log entry for every run
# (WriteEventLog), and a push notification to your phone (PushNotifyUrl, PushNotifyWhen).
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

# Event log entry + push notification for a finished run.
function Send-RunAlerts([hashtable]$Info) {
    $failed = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -notlike 'OK*' })
    $warned = @($Run.Results.Keys | Where-Object { $Run.Results[$_] -eq 'OK (warnings)' })
    $text = Get-RunSummaryText
    if ($Info.Restart) { $text += "`nRestart required." }
    if ($Info.ReportPath) { $text += "`nReport: $($Info.ReportPath)" }
    $id = if ($failed.Count) { 1002 } elseif ($warned.Count) { 1001 } else { 1000 }
    Write-RunEvent $id $text

    if (Test-PushWanted ([bool]$failed.Count)) {
        $title = "$env:COMPUTERNAME updates: $(if ($failed.Count) { "$($failed.Count) failed" } else { 'done' })"
        $body = if ($failed.Count) { ($failed | ForEach-Object { "${_}: $($Run.Results[$_])" }) -join "`n" } else { "$($Run.Results.Count) steps OK." }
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
