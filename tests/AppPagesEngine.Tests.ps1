# The pages with lists and tools (launcher\Pages*.cs) with PowerShell itself behind them, in a copy of the program with made-up
# logs. Nothing here changes this PC: no uninstalling, no removing, no restore points.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $App = [UpdateWindowsApp.App]; $Engine = [UpdateWindowsApp.Engine]; $Message = [UpdateWindowsApp.Message]; $Tools = [UpdateWindowsApp.PageTools]
    [UpdateWindowsApp.Ui]::OffScreen = $true
    [UpdateWindowsApp.HostWindow]::Quick = $true
    $root = Join-Path $TestTemp 'app'; $logs = Join-Path $root 'update-logs'
    New-Item -ItemType Directory -Force $logs | Out-Null
    Copy-Item "$RepoRoot\lib", "$RepoRoot\steps", "$RepoRoot\settings.psd1", "$RepoRoot\VERSION" $root -Recurse
    Set-Content "$root\settings.local.psd1" "@{ RestorePointBeforeChanges = `$false; ExtraSteps = @('Typed by hand') }"
    $App::Use($root, $logs)
    $App::Open = { param($Path) $script:did += "opens: $Path" }
    $Tools::Run = { param($File, $Arguments) $script:did += "starts: $File $Arguments"; $null }
    $Tools::Command = { param($PageHost, $Title, $Command) $script:did += "run: $PageHost $Title $Command"; $r = New-Object UpdateWindowsApp.CommandResult; $r.Well = $true; [Threading.Tasks.Task]::FromResult($r) }
    $Message::Answer = { param($Text, $Buttons) if ($Buttons -eq 'OK') { $script:did += "says: $Text"; 'OK' } else { $script:did += "asks: $Text"; 'Yes' } }
    function Wait-Page {
        $end = [datetime]::UtcNow.AddSeconds(60)
        do {
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            if ($script:page.Filled -and $script:page.Filled.IsCompleted -and -not $script:page.IsBusy -and -not $script:page.Stays) { return }
            Start-Sleep -Milliseconds 5
        } while ([datetime]::UtcNow -lt $end)
        throw 'The page is still busy.'
    }
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Wait-Page }
    function Show-Page($Page) {
        $script:page = $Page
        $script:window = New-Object UpdateWindowsApp.PageWindow $Page, $null
        [void]$script:window.Open($null)
        Wait-Page
        $Page
    }
    function New-Page([string]$Kind, [string]$Step) { $p = New-Object UpdateWindowsApp.MenuPick; if ($Step) { $p.Step = $Step }; Wait-App ("UpdateWindowsApp.${Kind}Page" -as [type])::Make($p) }

    $dir = "$logs\App lists\2026-12\2026-12-04_030000"
    New-Item -ItemType Directory -Force "$dir\before", "$dir\after", "$logs\Report\2026-12", "$logs\npm\2026-12", "$logs\state" | Out-Null
    Set-Content "$dir\before\npm-global.json" '{"dependencies":{"typescript":{"version":"5.3.0"}}}'
    Set-Content "$dir\after\npm-global.json" '{"dependencies":{"typescript":{"version":"5.4.0"}}}'
    Set-Content "$logs\npm\2026-12\2026-12-04.log" "one`nWARNING: two"
    Set-Content "$logs\Report\2026-12\2026-12-04_030000.html" 'x'
    Set-Content (Join-Path $logs 'history.csv') "`"Run`",`"Step`",`"Status`",`"Minutes`",`"Note`"`n`"2026-12-03 03:00`",`"npm`",`"OK`",`"1`",`"`"`n`"2026-12-04 03:00`",`"npm`",`"OK (warnings)`",`"1`",`"two`""
}
AfterAll { $Message::Answer = $null; Remove-TestFolder }

Describe 'Pages with PowerShell behind them' {
    BeforeEach { $script:did = @() }
    AfterEach {
        if ($script:window) { [void](Wait-App $script:window.TryClose()); $script:window = $null }
        if (Test-Path "$logs\window-errors.log") { Get-Content "$logs\window-errors.log" -Raw | Should -BeNullOrEmpty }
    }
    It 'lists the unused apps, uninstalls nothing that is not in the registry any more, and leaves one out' {
        Save-UnusedAppsState $logs @{ Run = '2026-12-04 03:00'; Days = 90; Since = '2025-01-14'; Apps = @('One', 'Two', 'Gone' | ForEach-Object { [pscustomobject]@{ Name = $_; Bytes = 1GB; LastUsed = '2026-01-01'; Uninstall = 'x.exe'; Key = $(if ($_ -eq 'Gone') { 'HKCU:\Software\update-windows-no-such-key' } else { $logs }) } }) }
        $p = Show-Page (New-Page UnusedApps)
        @($p.Rows | ForEach-Object { $_.Cells[0] }) | Should -Be @('One', 'Two')
        $p.Rows[0].Ticked = $true
        Invoke-Click $p.Uninstall
        $script:did | Should -Be @("says: Not uninstalled: One (it isn't as the list has it any more: the next run looks again).")
        $p.Rows[0].Ticked = $true   # (the list was filled anew)
        Invoke-Click $p.Ignore
        $script:did[1] | Should -BeLike 'says: Left out of the list from now on: One.*'
        $script:did[1] | Should -Not -BeLike "*Couldn't save*"
        (Import-PowerShellDataFile "$root\settings.local.psd1").UnusedAppsIgnore | Should -Contain 'One'
        @((Read-UnusedAppsState $logs).Apps | ForEach-Object Name) | Should -Be @('Two')
    }
    It 'leaves nothing out, and says why, when the settings cannot be saved' {
        Save-UnusedAppsState $logs @{ Run = '2026-12-04 03:00'; Days = 90; Since = '2025-01-14'; Apps = @([pscustomobject]@{ Name = 'Locked'; Bytes = 1GB; LastUsed = '2026-01-01'; Uninstall = 'x.exe'; Key = $logs }) }
        $p = Show-Page (New-Page UnusedApps)
        $p.Rows[0].Ticked = $true
        $open = [IO.File]::Open("$root\settings.local.psd1", 'Open', 'Read', 'Read')   # as another program has it
        try { Invoke-Click $p.Ignore } finally { $open.Close() }
        $script:did | Should -HaveCount 1
        $script:did[0] | Should -BeLike "says: Couldn't save the settings: *"
        $script:did[0] | Should -Not -BeLike '*preference variable*'
        $p.Rows.Count | Should -Be 1
        (Import-PowerShellDataFile "$root\settings.local.psd1").UnusedAppsIgnore | Should -Not -Contain 'Locked'
    }
    It 'says so when the list of unused apps cannot be saved' {
        $p = Show-Page (New-Page UnusedApps)
        $p.Rows[0].Ticked = $true
        $open = [IO.File]::Open("$logs\state\unused-apps.json", 'Open', 'Read', 'Read')
        try { Invoke-Click $p.Ignore } finally { $open.Close() }
        $script:did[0] | Should -Match 'being used|denied|open|process'
    }
    It 'goes back, and keeps it there' {
        $p = Show-Page (New-Page Undo)
        $p.Rows[0].Cells | Should -Be @('typescript', 'npm', '5.3.0', '5.4.0', 'Yes')
        $p.SelectedRow = $p.Rows[0]
        Invoke-Click $p.Go
        for ($i = 0; $i -lt 200 -and $script:did.Count -lt 3; $i++) { Wait-Page; Start-Sleep -Milliseconds 20 }   # saving it doesn't keep the page waiting
        $script:did[1] | Should -BeLike 'run: *PageWindow Going back to typescript 5.3.0 npm install -g typescript@5.3.0'
        $script:did[2] | Should -BeLike 'says: Later runs keep typescript 5.3.0.*'
        (Import-PowerShellDataFile "$root\settings.local.psd1").KeepPackages | Should -Contain 'typescript'
    }
    It 'compares two runs' {
        Invoke-Click (Show-Page (New-Page Compare)).CompareButton
        $script:did | Should -Be @("opens: $logs\Compare.html")
    }
    It 'lists the reports' {
        $p = Show-Page (New-Page AllReports)
        $row = $p.Rows | Where-Object Group -eq 'Runs'
        $row.Cells | Should -Be @('4 December 2026, 03:00', '1 with warnings')
    }
    It 'has the commands to install from a list' { (Show-Page (New-Page Reinstall)).Text.Text | Should -Be "# npm`r`nnpm install -g typescript" }
    It 'shows a log, and knows which step can run again' {
        $p = Show-Page (New-Page Log)
        $p.Text.Text | Should -Be "one`r`nWARNING: two"
        "$($p.Again.Visibility)" | Should -Be $(if (@($AllSteps | ForEach-Object Name) -contains 'npm') { 'Visible' } else { 'Collapsed' })
    }
    It 'looks at what starts with Windows' {
        $p = Show-Page (New-Page StartupApps)
        $p.Empty.Text | Should -Be 'Nothing starts with Windows.'
        $p.Rows.Count | Should -Be @(Get-StartupApps).Count
        $p.Changes.Count | Should -Be 0
    }
    It 'saves the extra steps, and keeps what was typed' {
        Set-Content "$root\lib\KnownTools.ps1" "@{ Name = 'Made up'; Help = 'x'; Requires = 'cmd'; Run = '1' }, @{ Name = 'Not there'; Help = 'x'; Requires = 'no-such-tool-xyz'; Run = '1' }"
        $p = Show-Page (New-Page ExtraSteps)
        @($p.Rows | ForEach-Object { $_.Cells[0] }) | Should -Be @('Made up')
        $p.Rows[0].Ticked = $true
        Invoke-Click $p.ApplyButton
        $script:did | Should -Be @('says: Saved 1 change. It counts from the next run.')
        (Import-PowerShellDataFile "$root\settings.local.psd1").ExtraSteps | Should -Be @('Typed by hand', 'Made up')
    }
    It 'finds the biggest files' {
        New-Item -ItemType Directory -Force "$TestTemp\big" | Out-Null
        foreach ($f in @(@('a.bin', 51MB), @('b.bin', 60MB), @('c.bin', 1MB))) { $s = [IO.File]::Create("$TestTemp\big\$($f[0])"); $s.SetLength($f[1]); $s.Close() }
        $p = Show-Page (New-Object UpdateWindowsApp.BiggestFilesPage (, [string[]]@("$TestTemp\big")))
        Invoke-Click $p.Look
        @($p.List.Items | ForEach-Object { $_.Cells[0] }) | Should -Be @('b.bin', 'a.bin')
        $p.Rows[0].Cells[3] | Should -Be (Format-ListDate (Get-Date))
    }
    It 'keeps a copy that turns out to be another file' {
        Set-Content "$TestTemp\one.bin" 'x'; Set-Content "$TestTemp\two.bin" 'y'
        ConvertTo-Json -Depth 5 @{ Run = '2026-12-04T12:45:00'; Groups = @(@{ Bytes = 1; Count = 2; Wasted = 1; Paths = @("$TestTemp\one.bin", "$TestTemp\two.bin") }) } | Set-Content "$logs\state\duplicate-files.json"
        $p = Show-Page (New-Page Duplicates)
        $p.Rows[0].Ticked = $true
        Invoke-Click $p.RemoveButton
        $script:did[1] | Should -BeLike "says: Sent 0 copies to the Recycle Bin.*$TestTemp\one.bin: it is not the same as the copy you keep"
        Test-Path "$TestTemp\one.bin" | Should -BeTrue
        $s = Get-Content "$logs\state\duplicate-files.json" -Raw | ConvertFrom-Json
        $s.Run | Should -Be '2026-12-04T12:45:00'
        $s.Groups[0].Paths | Should -Be @("$TestTemp\one.bin", "$TestTemp\two.bin")
    }
    It 'opens a real page only' {
        $yes = Wait-App ($Engine::Call('Test-WebAddress', @('Text', 'https://example.com/x')))
        $no = Wait-App ($Engine::Call('Test-WebAddress', @('Text', 'https://example.com/x" & calc')))
        "$yes $no" | Should -Be 'True False'
    }
}
