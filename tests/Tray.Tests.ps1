# Whether a run is going on, and the shortcuts (lib\Tray.ps1). The tray icon's own tests are the App*.Tests.ps1.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'A run going on' {
    It 'sees a run going on while it holds the lock' {
        # A lock of its own: a real run may be going on while the tests run.
        $name = "Local\UpdateWindowsTest-$(Get-Random)"
        Test-RunInProgress $name | Should -BeFalse
        $lock = New-Object Threading.Mutex($true, $name)
        try { Test-RunInProgress $name | Should -BeTrue } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        Test-RunInProgress $name | Should -BeFalse
    }
}

Describe 'Shortcuts' {
    It 'go on the desktop and in the Startup folder' {
        $p = Get-ShortcutPaths
        $p.Desktop | Should -BeLike "$([Environment]::GetFolderPath('Desktop'))\Update Windows.lnk"
        $p.Tray | Should -BeLike "$([Environment]::GetFolderPath('Startup'))\Update Windows tray.lnk"
    }
    It 'are added and removed one at a time' {
        $dir = Join-Path $TestTemp "lnk-$(Get-Random)"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Mock Get-ShortcutPaths { @{ Desktop = Join-Path $dir 'd.lnk'; Tray = Join-Path $dir 't.lnk' } }
        Mock Start-Process { }
        Mock Write-Host { }
        $copy = Join-Path $dir 'copy'; New-Item -ItemType Directory -Force $copy | Out-Null
        Set-Shortcut 'Desktop' $copy
        Test-Shortcut 'Desktop' | Should -BeTrue
        Test-Shortcut 'Tray' | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
        Set-Shortcut 'Tray' $RepoRoot
        Test-Shortcut 'Tray' | Should -BeTrue
        Should -Invoke Start-Process -Times 1 -Exactly   # the tray icon starts right away
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-ShortcutPaths).Desktop)
        $lnk.TargetPath | Should -BeLike '*\powershell.exe'
        $lnk.Arguments | Should -BeLike "*-WindowStyle Hidden*$copy\update.ps1*-Window Dashboard"
        # With the launcher there (an update from 1.0.0), they start that; what isn't there isn't added.
        Set-Content (Join-Path $copy $LauncherName) 'x'
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'powershell.exe'; Arguments = "-File `"$copy\update.ps1`" -Unattended" }) } }
        Mock Set-ScheduledTask { }
        Remove-Item (Get-ShortcutPaths).Tray
        Update-OwnSetup $copy
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-ShortcutPaths).Desktop)
        $lnk.TargetPath | Should -Be (Join-Path $copy $LauncherName)
        Test-Shortcut 'Tray' | Should -BeFalse
        # Only what the schedule starts changes, not when, as whom, or whether it's on.
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Action.Execute -eq (Join-Path $copy $LauncherName) -and $Action.Arguments -eq '-Unattended' -and -not $Trigger -and -not $Principal }
        Set-Shortcut 'Tray' $copy -NoStart
        # Another copy's stay as they are.
        Update-OwnSetup (Join-Path $dir 'other')
        # Nor one that is right already.
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = (Join-Path $copy $LauncherName); Arguments = '-Unattended' }) } }
        Update-OwnSetup $copy
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly
        # An older version's schedule ended a run when the charger was unplugged.
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = (Join-Path $copy $LauncherName); Arguments = '-Unattended' }); Settings = (New-ScheduledTaskSettingsSet) } }
        Update-OwnSetup $copy
        Should -Invoke Set-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Settings -and -not $Settings.StopIfGoingOnBatteries -and -not $Action }
        Set-Shortcut 'Desktop' $RepoRoot -Remove
        Test-Shortcut 'Desktop' | Should -BeFalse
        Test-Shortcut 'Tray' | Should -BeTrue
    }
    It 'the one an older installer put on every desktop counts, and goes too' {
        $dir = Join-Path $TestTemp "shared-$(Get-Random)"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Mock Get-ShortcutPaths { @{ Desktop = Join-Path $dir 'd.lnk'; Tray = Join-Path $dir 't.lnk'; Shared = Join-Path $dir 's.lnk' } }
        Mock Write-Host { }
        Test-Shortcut 'Desktop' | Should -BeFalse
        Set-Content (Join-Path $dir 's.lnk') 'x'
        Test-Shortcut 'Desktop' | Should -BeTrue
        Test-Shortcut 'Tray' | Should -BeFalse
        Set-Shortcut 'Desktop' $RepoRoot -Remove
        Test-Shortcut 'Desktop' | Should -BeFalse
    }
    It 'opens as you, also from an administrator''s window' {
        Mock Start-Process { }
        Mock Test-IsAdmin { $true }
        Open-AsUser 'C:\a b\t.lnk'
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq "$env:SystemRoot\explorer.exe" -and "$ArgumentList" -eq '"C:\a b\t.lnk"' }
        Mock Test-IsAdmin { $false }
        Open-AsUser 'C:\a b\t.lnk'
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'C:\a b\t.lnk' }
    }
}
