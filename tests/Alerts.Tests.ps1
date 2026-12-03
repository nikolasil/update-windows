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
