# The tray icon and the shortcuts (lib\Tray.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-Type -AssemblyName System.Drawing
    function New-Rows([string[]]$Statuses) { $Statuses | ForEach-Object { [pscustomobject]@{ Run = '2026-12-02 03:00'; Step = "s$(Get-Random)"; Status = $_ } } }
}
AfterAll { Remove-TestFolder }

Describe 'Tray status' {
    It '<Color> for <Case>' -ForEach @(
        @{ Case = 'no runs'; Statuses = @(); Running = $false; Color = 'gray' }
        @{ Case = 'all OK'; Statuses = @('OK', 'OK'); Running = $false; Color = 'green' }
        @{ Case = 'warnings'; Statuses = @('OK', 'OK (warnings)'); Running = $false; Color = 'yellow' }
        @{ Case = 'a failed step'; Statuses = @('OK (warnings)', 'FAILED (x)'); Running = $false; Color = 'red' }
        @{ Case = 'a run going on'; Statuses = @('FAILED (x)'); Running = $true; Color = 'blue' }
    ) {
        (Get-TrayStatus @(New-Rows $Statuses) $Running).Color | Should -Be $Color
    }
    It 'only the last run counts' {
        $rows = @([pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'a'; Status = 'FAILED (x)' }) + @(New-Rows 'OK')
        $s = Get-TrayStatus $rows $false
        $s.Color | Should -Be 'green'
        $s.Text | Should -Be "Update Windows`nLast run 2026-12-02 03:00`nall OK"
    }
    It 'shows which step a run is on' {
        $s = Get-TrayStatus @() $true ([pscustomobject]@{ Step = 'winget apps'; Number = 5; Total = 26 })
        $s.Color | Should -Be 'blue'
        $s.Text | Should -Be "Update Windows: running`nStep 5 of 26`nwinget apps"
        (Get-TrayStatus @() $true ([pscustomobject]@{ Step = 'x' * 80; Number = 5; Total = 26 })).Text.Length | Should -BeLessOrEqual 63
    }
    It 'keeps the tooltip within 63 characters' {
        (Get-TrayStatus @(New-Rows (@('FAILED (x)') * 3)) $false).Text.Length | Should -BeLessOrEqual 63
        (Get-TrayStatus @(New-Rows (@('FAILED (x)') * 12 + @('OK (warnings)') * 12)) $false $null 100).Text.Length | Should -BeLessOrEqual 63
    }
    It 'shows the health score' {
        (Get-TrayStatus @(New-Rows 'OK') $false $null 87).Text | Should -Be "PC health 87/100`nLast run 2026-12-02 03:00`nall OK"
    }
    It 'draws an icon for each status' {
        foreach ($c in 'green', 'yellow', 'red', 'blue', 'gray') { New-StatusIcon $c | Should -BeOfType [Drawing.Icon] }
    }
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
        Set-Shortcut 'Desktop' $RepoRoot
        Test-Shortcut 'Desktop' | Should -BeTrue
        Test-Shortcut 'Tray' | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
        Set-Shortcut 'Tray' $RepoRoot
        Test-Shortcut 'Tray' | Should -BeTrue
        Should -Invoke Start-Process -Times 1 -Exactly   # the tray icon starts right away
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Get-ShortcutPaths).Desktop)
        $lnk.TargetPath | Should -Be (Join-Path $RepoRoot 'menu.cmd')
        Set-Shortcut 'Desktop' $RepoRoot -Remove
        Test-Shortcut 'Desktop' | Should -BeFalse
        Test-Shortcut 'Tray' | Should -BeTrue
    }
}
