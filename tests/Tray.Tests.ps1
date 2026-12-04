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
    It 'keeps the tooltip within 63 characters' {
        (Get-TrayStatus @(New-Rows (@('FAILED (x)') * 3)) $false).Text.Length | Should -BeLessOrEqual 63
    }
    It 'draws an icon for each status' {
        foreach ($c in 'green', 'yellow', 'red', 'blue', 'gray') { New-StatusIcon $c | Should -BeOfType [Drawing.Icon] }
    }
    It 'sees no run going on' { Test-RunInProgress | Should -BeFalse }
}

Describe 'Shortcuts' {
    It 'go on the desktop and in the Startup folder' {
        $p = Get-ShortcutPaths
        $p.Desktop | Should -BeLike "$([Environment]::GetFolderPath('Desktop'))\Update Windows.lnk"
        $p.Tray | Should -BeLike "$([Environment]::GetFolderPath('Startup'))\Update Windows tray.lnk"
    }
}
