# Waiting while the PC is in use, and the morning summary (lib\Presence.ps1).

# Mock bodies run in another scope, so the fake clock they share with the tests is global.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder; Remove-Variable -Name Clock, InUseUntil -Scope Global -ErrorAction SilentlyContinue }

Describe 'Is the PC in use' {
    It 'measures the idle time' {
        $idle = Get-IdleMinutes
        if ($null -ne $idle) { $idle | Should -BeGreaterOrEqual 0 }
    }
    It 'counts recent keyboard or mouse use' {
        Mock Get-IdleMinutes { 2.5 }
        Get-PCInUseReason | Should -Be 'the keyboard or mouse was used 2 min ago'
    }
    It 'counts a full-screen app' {
        Mock Get-IdleMinutes { 60 }
        Mock Get-UserNotificationState { 3 }
        Get-PCInUseReason | Should -BeLike '*full-screen*'
    }
    It 'counts a call' {
        Mock Get-IdleMinutes { 60 }
        Mock Get-UserNotificationState { 5 }
        Mock Get-AppUsingMicOrCamera { 'Teams.exe' }
        Get-PCInUseReason | Should -Be 'the microphone or camera is in use (Teams.exe)'
    }
    It 'is free otherwise' {
        Mock Get-IdleMinutes { 60 }
        Mock Get-UserNotificationState { 5 }
        Mock Get-AppUsingMicOrCamera { $null }
        Get-PCInUseReason | Should -BeNullOrEmpty
    }
}

Describe 'Waiting while the PC is in use' {
    BeforeEach {
        $global:Clock = [datetime]'2026-06-30 03:00'
        Mock Get-Date { $global:Clock }
        Mock Start-Sleep { $global:Clock = $global:Clock.AddSeconds($Seconds) }
        Mock Write-Host {}
        Mock Get-PCInUseReason { if ($global:Clock -lt $global:InUseUntil) { 'busy' } }
    }
    It 'starts at once when the PC is free' {
        $global:InUseUntil = $global:Clock
        Wait-WhilePCInUse @{ WaitWhileInUseMinutes = 120 } | Should -Be 0
        Should -Invoke Start-Sleep -Times 0 -Exactly
    }
    It 'waits until the PC is free' {
        $global:InUseUntil = $global:Clock.AddMinutes(25)
        Wait-WhilePCInUse @{ WaitWhileInUseMinutes = 120 } | Should -Be 25
    }
    It 'starts anyway after WaitWhileInUseMinutes' {
        $global:InUseUntil = $global:Clock.AddHours(10)
        Wait-WhilePCInUse @{ WaitWhileInUseMinutes = 30 } | Should -Be 30
        Should -Invoke Write-Host -ParameterFilter { $Object -like 'Still in use after 30 min*' }
    }
}

Describe 'Morning summary' {
    BeforeEach {
        $Run.Results = [ordered]@{ 'winget apps' = 'OK'; 'npm' = 'OK' }
        $Run.Notes = @{}
        $Run.Settings.MorningSummary = 'changes'
        $Run.Unattended = $true
        Remove-Item -LiteralPath (Get-MorningSummaryPath) -Force -ErrorAction SilentlyContinue
    }
    It 'says when everything was already up to date' {
        $s = New-MorningSummary @{ Warnings = @(); Changes = @() }
        $s.Title | Should -BeLike 'Updates (*): everything was already up to date'
        $s.News | Should -BeFalse
        $s.Lines | Should -Be 'All 2 steps OK.'
    }
    It 'lists the updated apps' {
        $changes = @([pscustomobject]@{ Name = 'Git'; Before = '2.50'; After = '2.51' }, [pscustomobject]@{ Name = 'New app'; Before = $null; After = '1.0' })
        $s = New-MorningSummary @{ Warnings = @(); Changes = $changes }
        $s.Title | Should -BeLike '*: 2 apps updated'
        $s.News | Should -BeTrue
        $s.Lines | Should -Contain '  Git: 2.50 -> 2.51'
        $s.Lines | Should -Contain '  New app: new -> 1.0'
    }
    It 'puts failed steps, warnings and a restart first' {
        $Run.Results['npm'] = 'FAILED (exit code 1)'
        $s = New-MorningSummary @{ Warnings = @('C: is filling up'); Changes = @(); Restart = $true }
        $s.Title | Should -BeLike '*: 1 step failed'
        $s.Lines[0] | Should -Be 'FAILED  npm: FAILED (exit code 1)'
        $s.Lines | Should -Contain 'Warning  C: is filling up'
        $s.Lines | Should -Contain 'Restart the PC to finish installing the updates.'
    }
    It 'says why a run was cancelled' {
        $s = New-MorningSummary @{} @('Only 3 GB free on C:')
        $s.Title | Should -BeLike "Updates didn't run*"
        $s.Lines[0] | Should -Be 'Only 3 GB free on C:'
        $s.Lines[1] | Should -BeLike 'Nothing was updated.*'
        $s.News | Should -BeTrue
    }
    It 'follows MorningSummary' {
        Test-MorningSummaryWanted 'changes' @{ News = $false } | Should -BeFalse
        Test-MorningSummaryWanted 'changes' @{ News = $true } | Should -BeTrue
        Test-MorningSummaryWanted 'always' @{ News = $false } | Should -BeTrue
        Test-MorningSummaryWanted 'never' @{ News = $true } | Should -BeFalse
    }
    Context 'after a scheduled run' {
        BeforeEach {
            Mock Start-Process {}
            Mock Write-Host {}
        }
        It 'saves it and starts a waiter when nobody is at the PC' {
            Mock Get-IdleMinutes { 45 }
            Request-MorningSummary @{ Title = 'T'; Lines = @('a', 'b'); News = $true } 'C:\r.html' 'C:\x\update.ps1'
            $saved = Get-Content -LiteralPath (Get-MorningSummaryPath) -Raw | ConvertFrom-Json
            $saved.Title | Should -Be 'T'
            @($saved.Lines) | Should -Be @('a', 'b')
            $saved.ReportPath | Should -Be 'C:\r.html'
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { "$ArgumentList" -like '*"C:\x\update.ps1" -MorningSummary' }
        }
        It 'does nothing when someone is at the PC' {
            Mock Get-IdleMinutes { 1 }
            Request-MorningSummary @{ Title = 'T'; Lines = @(); News = $true } $null 'C:\x\update.ps1'
            Should -Invoke Start-Process -Times 0 -Exactly
        }
        It 'does nothing when not wanted, or for a run started by hand' {
            Mock Get-IdleMinutes { 45 }
            Request-MorningSummary @{ Title = 'T'; Lines = @(); News = $false } $null 'C:\x\update.ps1'
            $Run.Unattended = $false
            Request-MorningSummary @{ Title = 'T'; Lines = @(); News = $true } $null 'C:\x\update.ps1'
            Should -Invoke Start-Process -Times 0 -Exactly
            Test-Path -LiteralPath (Get-MorningSummaryPath) | Should -BeFalse
        }
    }
    Context 'when someone is back' {
        BeforeEach {
            Mock Show-MorningSummaryWindow {}
            Mock Start-Sleep {}
            Mock Get-IdleMinutes { 0.2 }
        }
        It 'shows the saved summary once and removes it' {
            New-Item -ItemType Directory -Force -Path (Split-Path (Get-MorningSummaryPath)) | Out-Null
            @{ Run = 'x'; Title = 'T'; Lines = @('a'); ReportPath = '' } | ConvertTo-Json | Set-Content -LiteralPath (Get-MorningSummaryPath)
            Show-MorningSummaryWhenBack
            Should -Invoke Show-MorningSummaryWindow -Times 1 -Exactly -ParameterFilter { $Title -eq 'T' -and $Lines -eq 'a' }
            Test-Path -LiteralPath (Get-MorningSummaryPath) | Should -BeFalse
        }
        It 'stops waiting once a newer run left its own summary' {
            New-Item -ItemType Directory -Force -Path (Split-Path (Get-MorningSummaryPath)) | Out-Null
            @{ Run = 'x'; Title = 'T'; Lines = @('a') } | ConvertTo-Json | Set-Content -LiteralPath (Get-MorningSummaryPath)
            Mock Get-IdleMinutes { 60 }
            Mock Start-Sleep { @{ Run = 'y'; Title = 'T2'; Lines = @('b') } | ConvertTo-Json | Set-Content -LiteralPath (Get-MorningSummaryPath) }
            Show-MorningSummaryWhenBack
            Should -Invoke Start-Sleep -Times 1 -Exactly
            Should -Invoke Show-MorningSummaryWindow -Times 0 -Exactly
            Test-Path -LiteralPath (Get-MorningSummaryPath) | Should -BeTrue   # for the newer run's waiter
            Remove-Item -LiteralPath (Get-MorningSummaryPath)
        }
        It 'does nothing without a saved summary' {
            Show-MorningSummaryWhenBack
            Should -Invoke Show-MorningSummaryWindow -Times 0 -Exactly
        }
    }
}
