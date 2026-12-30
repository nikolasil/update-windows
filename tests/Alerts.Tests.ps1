# Event Log entries and push notifications (lib\Alerts.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    function Get-Json($Request) { [Text.Encoding]::UTF8.GetString($Request.Body) | ConvertFrom-Json }
}
AfterAll { Remove-TestFolder }

Describe 'Push requests' {
    It 'Discord webhooks get JSON content' {
        $r = New-PushRequest 'https://discord.com/api/webhooks/1/abc' 'Title' 'Body'
        $r.ContentType | Should -BeLike 'application/json*'
        (Get-Json $r).content | Should -Be "**Title**`nBody"
    }
    It 'Slack webhooks get JSON text' {
        (Get-Json (New-PushRequest 'https://hooks.slack.com/services/A/B/C' 'Title' 'Body')).text | Should -Be "*Title*`nBody"
    }
    It 'Telegram gets the chat id from the URL' {
        $r = New-PushRequest 'https://api.telegram.org/bot123:abc/sendMessage?chat_id=-100200' 'Title' 'Body'
        $r.Uri | Should -Be 'https://api.telegram.org/bot123:abc/sendMessage'
        (Get-Json $r).chat_id | Should -Be '-100200'
        (Get-Json $r).text | Should -Be "Title`nBody"
    }
    It 'anything else (ntfy) gets plain text with a Title header' {
        $r = New-PushRequest 'https://ntfy.sh/my-topic' 'PC: 2 failed' "line 1`nline 2"
        $r.ContentType | Should -BeLike 'text/plain*'
        $r.Headers.Title | Should -Be 'PC: 2 failed'
        [Text.Encoding]::UTF8.GetString($r.Body) | Should -Be "line 1`nline 2"
    }
    It 'text that is not plain ASCII survives in the body and is dropped from headers' {
        $greek = -join [char[]](0x0395, 0x03BD, 0x03B7)   # Greek letters (this file is plain ASCII)
        $r = New-PushRequest 'https://ntfy.sh/t' "$greek ok" $greek
        $r.Headers.Title | Should -Be ' ok'
        [Text.Encoding]::UTF8.GetString($r.Body) | Should -Be $greek
    }
}

Describe 'When to push' {
    AfterEach { $Run.Settings.PushNotifyUrl = ''; $Run.Settings.PushNotifyWhen = 'problems' }
    It 'never without a URL' { $Run.Settings.PushNotifyWhen = 'always'; Test-PushWanted $true | Should -BeFalse }
    It "'problems' pushes only problems" {
        $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'
        Test-PushWanted $true | Should -BeTrue
        Test-PushWanted $false | Should -BeFalse
    }
    It "'always' pushes every run" { $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'; $Run.Settings.PushNotifyWhen = 'always'; Test-PushWanted $false | Should -BeTrue }
    It "'never' pushes nothing" { $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'; $Run.Settings.PushNotifyWhen = 'never'; Test-PushWanted $true | Should -BeFalse }
}

Describe 'Alerts after a run' {
    BeforeAll {
        Mock Write-RunEvent { }
        Mock Send-PushNotification { }
        $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'
    }
    BeforeEach { $Run.Results.Clear(); $Run.Notes.Clear() }

    It 'an all-OK run is logged as event 1000 and not pushed' {
        $Run.Results['A'] = 'OK'
        Send-RunAlerts @{ Restart = $false }
        Should -Invoke Write-RunEvent -Times 1 -Exactly -ParameterFilter { $Id -eq 1000 -and $Message -like 'A: OK*' }
        Should -Invoke Send-PushNotification -Times 0 -Exactly
    }
    It 'warnings are event 1001' {
        $Run.Results['A'] = 'OK (warnings)'
        Send-RunAlerts @{}
        Should -Invoke Write-RunEvent -Times 1 -Exactly -ParameterFilter { $Id -eq 1001 }
    }
    It 'a failed step is event 1002 and is pushed, naming the step' {
        $Run.Results['A'] = 'OK'; $Run.Results['winget apps'] = 'FAILED (exit code 1)'
        Send-RunAlerts @{ Restart = $true }
        Should -Invoke Write-RunEvent -Times 1 -Exactly -ParameterFilter { $Id -eq 1002 -and $Message -like '*Restart required*' }
        Should -Invoke Send-PushNotification -Times 1 -Exactly -ParameterFilter { $Title -like '*1 failed' -and $Body -like 'winget apps: FAILED*' }
    }
    It 'a cancelled run is event 1003 and is pushed' {
        Send-CancelAlerts @('No internet connection.')
        Should -Invoke Write-RunEvent -Times 1 -Exactly -ParameterFilter { $Id -eq 1003 }
        Should -Invoke Send-PushNotification -Times 1 -Exactly -ParameterFilter { $Body -eq 'No internet connection.' }
    }
}

Describe 'Event log' {
    It 'writes nothing when WriteEventLog is off' {
        Mock Write-EventLog { }
        $Run.Settings.WriteEventLog = $false
        try { Write-RunEvent 1000 'x' } finally { $Run.Settings.WriteEventLog = $true }
        Should -Invoke Write-EventLog -Times 0 -Exactly
    }
}

Describe 'Weekly digest' {
    It 'is due on the first run on or after the day, once a week' -ForEach @(
        @{ Last = '2026-11-30 03:00'; Now = '2026-12-06 03:00'; Due = $false }   # Monday's went out, now Sunday
        @{ Last = '2026-11-30 03:00'; Now = '2026-12-07 03:00'; Due = $true }    # next Monday
        @{ Last = '2026-11-30 03:00'; Now = '2026-12-09 03:00'; Due = $true }    # missed Monday, Wednesday then
        @{ Last = '2026-12-07 03:00'; Now = '2026-12-07 15:00'; Due = $false }   # already sent today
        @{ Last = $null; Now = '2026-12-07 03:00'; Due = $false }                # the first one waits
    ) {
        $last = if ($Last) { [datetime]$Last } else { $null }
        Test-DigestDue 'Monday' $last ([datetime]$Now) | Should -Be $Due
    }
    It 'sums up the week' {
        $Run.LogRoot = Join-Path $TestTemp 'digest-logs'
        $now = [datetime]'2026-12-07 08:00'
        New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
        @(
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'winget apps'; Status = 'OK'; Minutes = '2'; Note = '' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = 'winget apps'; Status = 'FAILED (exit code 1)'; Minutes = '2'; Note = '' }
            [pscustomobject]@{ Run = '2026-11-20 03:00'; Step = 'npm'; Status = 'FAILED (x)'; Minutes = '2'; Note = '' }
        ) | Export-Csv -LiteralPath (Get-HistoryPath) -NoTypeInformation
        @(
            [pscustomobject]@{ Run = '2026-11-29 03:00'; Drive = 'C:'; Label = ''; FreeGB = '160'; SizeGB = '430' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Drive = 'C:'; Label = ''; FreeGB = '155.5'; SizeGB = '430' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Drive = 'D:'; Label = 'Data'; FreeGB = '266'; SizeGB = '500' }
        ) | Export-Csv -LiteralPath (Get-DiskSpacePath) -NoTypeInformation
        @(
            [pscustomobject]@{ Run = '2026-12-01 03:00'; Measure = 'Apps updated'; Item = ''; Value = '3' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Measure = 'Apps updated'; Item = ''; Value = '4' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Measure = 'App crashes'; Item = ''; Value = '2' }
            [pscustomobject]@{ Run = '2026-12-02 03:00'; Measure = 'Startup seconds'; Item = ''; Value = '20' }
            [pscustomobject]@{ Run = '2026-12-03 03:00'; Measure = 'Startup seconds'; Item = ''; Value = '30' }
        ) | Export-Csv -LiteralPath (Get-TrendsPath) -NoTypeInformation
        $d = New-WeeklyDigest $now
        $d.Title | Should -BeLike '* - the week in updates (Nov 30 - Dec 7)'
        $d.Lines | Should -Contain 'Runs: 2 (1 with a failed step: winget apps)'
        $d.Lines | Should -Contain 'Apps updated: 7'
        $d.Lines | Should -Contain 'Free space: C: 156 GB (-4.5), D: (Data) 266 GB (+0)'
        $d.Lines | Should -Contain 'Crashes: 0 blue screens, 0 unexpected shutdowns, 2 app crashes, 0 app hangs'
        $d.Lines | Should -Contain 'Startup: 25 s on average'
    }
    It 'is nothing without runs' {
        New-WeeklyDigest ([datetime]'2027-06-01') | Should -BeNullOrEmpty
    }
    Context 'sending' {
        BeforeEach {
            $Run.LogRoot = Join-Path $TestTemp "digest-send-$(Get-Random)"
            $Run.Settings.WeeklyDigest = 'Monday'
            $Run.Settings.PushNotifyUrl = 'https://ntfy.sh/x'
            Mock Show-Toast { }
            Mock Send-PushNotification { }
            Mock Write-Host { }
            Mock New-WeeklyDigest { @{ Title = 'T'; Lines = @('a') } }
            Mock Test-NotificationsQuiet { $false }
        }
        AfterEach { $Run.Settings.PushNotifyUrl = '' }
        It 'starts counting the first time, without sending' {
            Send-WeeklyDigest ([datetime]'2026-12-07 03:00')
            Should -Invoke Show-Toast -Times 0 -Exactly
            Test-Path -LiteralPath (Join-Path $Run.LogRoot 'state\weekly-digest.txt') | Should -BeTrue
        }
        It 'sends a notification and a push when due, once' {
            Send-WeeklyDigest ([datetime]'2026-12-01 03:00')
            Send-WeeklyDigest ([datetime]'2026-12-07 03:00')
            Send-WeeklyDigest ([datetime]'2026-12-07 15:00')
            Should -Invoke Show-Toast -Times 1 -Exactly
            Should -Invoke Send-PushNotification -Times 1 -Exactly -ParameterFilter { $Title -eq 'T' }
        }
        It 'hands the summary to the morning when the quiet hours hold its notification back' {
            $Run.Settings.Notifications = $true
            Send-WeeklyDigest ([datetime]'2026-12-01 03:00')
            Mock Test-NotificationsQuiet { $true }
            (Send-WeeklyDigest ([datetime]'2026-12-07 03:00')).Title | Should -Be 'T'
        }
        It "sends nothing with 'never'" {
            $Run.Settings.WeeklyDigest = 'never'
            Send-WeeklyDigest ([datetime]'2026-12-01 03:00')
            Send-WeeklyDigest ([datetime]'2026-12-07 03:00')
            Should -Invoke Show-Toast -Times 0 -Exactly
        }
    }
}
