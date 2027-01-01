# The pages with lists and tools in "Update Windows.exe" (launcher\Pages*.cs), off the screen. What they ask of PowerShell is
# done by the functions of lib\ here, with those that would change this PC replaced (Use-TestEngine).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $App = [UpdateWindowsApp.App]; $Engine = [UpdateWindowsApp.Engine]; $Message = [UpdateWindowsApp.Message]; $Tools = [UpdateWindowsApp.PageTools]
    [UpdateWindowsApp.Ui]::OffScreen = $true
    [UpdateWindowsApp.HostWindow]::Quick = $true
    $App::Admin = New-TestAnswer $true
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Wait-Page }
    # A click on a check box, as the mouse does it: the tick changes, then the click is told.
    function Invoke-Tick($Box, [bool]$On) { $Box.IsChecked = $On; Invoke-Click $Box }
    function Wait-Ui([scriptblock]$Until, [int]$Seconds = 20) {
        $end = [datetime]::UtcNow.AddSeconds($Seconds)
        do {
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            if (& $Until) { return }
            Start-Sleep -Milliseconds 5
        } while ([datetime]::UtcNow -lt $end)
        throw "Waited for nothing: $Until"
    }
    function Wait-Page { if ($script:page -and $script:page.Host) { Wait-Ui { $script:page.IsGone -or ($script:page.Filled -and $script:page.Filled.IsCompleted -and -not $script:page.IsBusy -and -not $script:page.Stays) } } }
    # Makes the page ($Kind: 'UnusedApps' ...); its message when there is nothing to open.
    function New-Page([string]$Kind, [hashtable]$Pick = @{}) {
        $p = New-Object UpdateWindowsApp.MenuPick
        foreach ($k in $Pick.Keys) { $p.$k = $Pick[$k] }
        $made = Wait-App ("UpdateWindowsApp.${Kind}Page" -as [type])::Make($p)
        if ($made) { $made } else { $p.Message }
    }
    # Shows it, and waits until it's filled.
    function Show-Page($Page) {
        $script:page = $Page
        $script:window = New-Object UpdateWindowsApp.PageWindow $Page, $null
        [void]$script:window.Open($null)
        Wait-Page
        $Page
    }
    function Close-Page { if ($script:window) { $script:page.Stays = $false; $script:answer = 'No'; [void](Wait-App $script:window.TryClose()); $script:window = $null; $script:page = $null } }
    function Get-Shown($Page, [int]$Cell = 0) { @($Page.List.Items | ForEach-Object { $_.Cells[$Cell] }) -join ',' }
    # Ticks the rows shown at these places in the table (0: the top one).
    function Set-ShownTicks($Page, [int[]]$At) {
        $Page.TickAll($false)
        foreach ($i in $At) { $Page.List.Items[$i].Ticked = $true }
    }
    # The functions of lib\ of this process, which the tests can mock.
    function Use-TestEngine {
        $Engine::Fake = {
            param($Text, $Values)
            try {
                if ($Text -match '^[\w-]+\z') {
                    $named = @{}
                    for ($i = 0; $i + 1 -lt $Values.Count; $i += 2) { $named[$Values[$i]] = $Values[$i + 1] }
                    $script:asked += $Text
                    $r = @(& $Text @named)
                } else { $r = @(& ([scriptblock]::Create($Text)) @Values) }
                , $r
            } catch { $_.Exception }
        }
    }
    $was = @{ Open = $App::Open; Run = $Tools::Run; Command = $Tools::Command; Root = $App::Root }
}
AfterAll { $Engine::Fake = $null; Remove-TestFolder }

Describe 'Pages with lists and tools' {
    BeforeEach {
        $script:did = @(); $script:questions = @(); $script:shown = @(); $script:asked = @(); $script:answer = 'Yes'
        $LogRoot = Join-Path $TestTemp "pages-$(Get-Random)"
        [void](New-Item -ItemType Directory -Force $LogRoot)
        $Run.LogRoot = $LogRoot
        $App::Use($RepoRoot, $LogRoot)
        $App::Open = { param($Path) $script:did += "opens: $Path" }
        $Tools::Run = { param($File, $Arguments) $script:did += "starts: $File $Arguments"; $null }
        $Tools::Command = { param($PageHost, $Title, $Command, $Lead, $Done) $script:did += "run: $Command"; $script:command = @($PageHost, $Title, $Lead, $Done); $r = New-Object UpdateWindowsApp.CommandResult; $r.Well = $script:well; $r.GoesOn = $script:goesOn; [Threading.Tasks.Task]::FromResult($r) }
        $script:well = $true; $script:goesOn = $false
        $Message::Answer = { param($Text, $Buttons) if ($Buttons -eq 'OK') { $script:did += "says: $Text"; 'OK' } else { $script:questions += $Text; $script:answer } }
        Use-TestEngine
        Mock Update-RunSettings { }
        Mock New-SafetyRestorePoint { $script:did += "restore point: $What"; 'made' }
        Mock Start-Process { throw 'nothing may start here' }
        Mock Remove-DriverPackage { throw 'not here' }
        Mock Remove-FileToRecycleBin { throw 'not here' }
        Mock Set-StartupAppEnabled { throw 'not here' }
        Mock New-RestorePointNow { throw 'not here' }
        Mock Add-LocalSettingItems { $script:did += "$Name + $($Items -join ',')"; $Items }
    }
    AfterEach {
        Close-Page
        $errors = Join-Path $LogRoot 'window-errors.log'
        if (Test-Path $errors) { Get-Content $errors -Raw | Should -BeNullOrEmpty }
        $App::Open = $was.Open; $Tools::Run = $was.Run; $Tools::Command = $was.Command; $Message::Answer = $null; $Engine::Fake = $null
    }

    Context 'nothing to open' {
        It 'says so for <Kind>' -ForEach @(
            @{ Kind = 'UnusedApps'; Says = 'No list yet: the next run looks for apps you no longer use.' }
            @{ Kind = 'Undo'; Says = "No run has saved its lists of installed apps yet, so there's nothing to go back to. Runs save them when `"*`" is on in the settings." }
            @{ Kind = 'Compare'; Says = 'There need to be two runs to compare.' }
            @{ Kind = 'Reinstall'; Says = "No run has saved its lists of installed apps yet. Runs save them when `"*`" is on in the settings." }
            @{ Kind = 'Log'; Says = 'No logs yet. Each run writes one for every step.' }
            @{ Kind = 'Duplicates'; Says = 'No search for duplicate files yet: a run looks for them every few days (`"*`" in the settings).' }
        ) {
            Mock Get-RunHistory { [pscustomobject]@{ Run = '2026-12-01 03:00'; Step = 'x' } }
            New-Page $Kind | Should -BeLike $Says.Replace('`"', '"')
        }
    }

    Context 'unused apps' {
        BeforeEach {
            $apps = @(foreach ($a in @(@('Zebra', 9), @('Apple', 5), @('Mango', 7), @('Berry', 1))) {
                $key = Join-Path $LogRoot "$($a[0]).key"   # stands for the app's registry key: gone once uninstalled
                Set-Content $key 'x'
                [pscustomobject]@{ Name = $a[0]; Bytes = $a[1] * 1GB; LastUsed = $(if ($a[0] -ne 'Berry') { '2026-01-01' }); Uninstall = "$($a[0]).exe /remove"; Key = $key }
            })
            Save-UnusedAppsState $LogRoot @{ Run = '2025-12-04 03:00'; Days = 90; Since = '2025-01-14'; Apps = $apps }
            Mock Get-CurrentUninstall { if (Test-Path $App.Key) { @{ Text = "$($App.Uninstall)"; User = $script:forUser } } }
            $script:forUser = $false; $script:cancelled = $false
            Mock Get-CimInstance { }
            $Tools::Run = { param($File, $Arguments) $script:did += "uninstall: $File $Arguments"; if ($script:cancelled) { throw 'cancelled by the user' }; Remove-Item (Join-Path $LogRoot ($File -replace 'exe$', 'key')); $null }
        }
        It 'lists them, the biggest first, without those uninstalled since' {
            Remove-Item "$LogRoot\Mango.key"
            $p = Show-Page (New-Page UnusedApps)
            Get-Shown $p | Should -Be 'Zebra,Apple,Berry'
            $p.List.Items[0].Cells | Should -Be @('Zebra', (Format-Size 9GB), '1 January 2026')
            $p.List.Items[2].Cells[2] | Should -Be 'not since the records began'
            $p.Summary.Text | Should -Be "3 apps not opened in 90 days or more, $(Format-Size 15GB) in all. Found by the run on 4 December 2025 at 03:00. Tick the ones you don't need."
            $p.Note.Text | Should -BeLike '*its records go back to 14 January 2025*'
            $p.Uninstall.IsEnabled | Should -BeFalse
            Set-ShownTicks $p 0, 1
            $p.Count.Text | Should -Be "2 apps ticked, $(Format-Size 14GB)"
            $p.Uninstall.IsEnabled | Should -BeTrue
        }
        It 'uninstalls the ticked ones, each after its question, and a restore point first' {
            $p = Show-Page (New-Page UnusedApps)
            $script:shown += Get-Shown $p
            $p.Sort(0, $false)
            $script:shown += Get-Shown $p
            Set-ShownTicks $p 0, 2           # Apple and Mango
            Invoke-Click $p.Uninstall
            $script:shown += Get-Shown $p
            $script:shown += $p.Ticked.Count
            $p.Sort(1, $false)               # the smallest first
            Set-ShownTicks $p 1              # Zebra
            Invoke-Click $p.Uninstall
            $script:shown += Get-Shown $p
            $script:shown | Should -Be @('Zebra,Mango,Apple,Berry', 'Apple,Berry,Mango,Zebra', 'Berry,Zebra', 0, 'Berry')
            $script:questions | Should -Be @('Apple', 'Mango', 'Zebra' | ForEach-Object { "Uninstall $_ ($(Format-Size (@{ Apple = 5GB; Mango = 7GB; Zebra = 9GB }[$_])))?`n`nIts own uninstaller opens: follow it there. It starts $_.exe. To get the app back you'd install it again." })
            $script:did | Should -Be @('restore point: uninstalling Apple', 'uninstall: Apple.exe /remove', 'uninstall: Mango.exe /remove', 'says: Uninstalled: Apple, Mango.',
                                       'restore point: uninstalling Zebra', 'uninstall: Zebra.exe /remove', 'says: Uninstalled: Zebra.')
            @((Read-UnusedAppsState $LogRoot).Apps | ForEach-Object Name) | Should -Be @('Berry')
        }
        It "opens Windows' own list for an app installed for one user" {
            $script:forUser = $true
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 0; Invoke-Click $p.Uninstall
            $script:questions[0] | Should -BeLike "*It is installed for you only: Windows' list of installed apps opens. Uninstall it there.*"
            $script:did[0] | Should -Be 'opens: ms-settings:appsfeatures'
            $script:did[1] | Should -BeLike 'says: Still installed: Zebra. Its uninstaller may still be open*'
            $script:did | Should -HaveCount 2
        }
        It 'uninstalls nothing when the answer is <Answer>' -ForEach @(@{ Answer = 'No'; Questions = 2 }, @{ Answer = 'Cancel'; Questions = 1 }) {
            $script:answer = $Answer
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 0, 1; Invoke-Click $p.Uninstall
            $script:questions | Should -HaveCount $Questions
            $script:did | Should -BeNullOrEmpty
            Get-Shown $p | Should -Be 'Zebra,Mango,Apple,Berry'
        }
        It 'skips one that is not as the list has it, or that has no uninstaller, and one that would not start' {
            $s = Read-UnusedAppsState $LogRoot
            ($s.Apps | Where-Object Name -eq 'Apple').Uninstall = ' '
            Save-UnusedAppsState $LogRoot $s
            $p = Show-Page (New-Page UnusedApps)
            Remove-Item "$LogRoot\Mango.key"      # while the page was open
            $script:cancelled = $true
            Set-ShownTicks $p 0, 1, 2; Invoke-Click $p.Uninstall
            $script:questions | Should -HaveCount 1
            $script:did[-1] | Should -Be ("says: Uninstalled: Mango.`n`nNot uninstalled: Zebra (cancelled by the user); Apple (it has no uninstaller of its own: try Windows Settings > Apps > Installed apps); " +
                                          "Mango (it isn't as the list has it any more: the next run looks again).")
        }
        It 'gives a link to the app that owns it' {
            $s = Read-UnusedAppsState $LogRoot
            ($s.Apps | Where-Object Name -eq 'Zebra').Uninstall = 'steam://uninstall/1'
            Save-UnusedAppsState $LogRoot $s
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 0; Invoke-Click $p.Uninstall
            $script:questions[0] | Should -BeLike '*It starts steam://uninstall/1.*'
            $script:did[0, 1] | Should -Be @('restore point: uninstalling Zebra', 'opens: steam://uninstall/1')
        }
        It 'drops an uninstalled app from the table also when the list cannot be saved, and says so' {
            Mock Save-UnusedAppsState { Write-Error 'the file is open elsewhere' }   # as Set-Content says it
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 0; Invoke-Click $p.Uninstall
            Get-Shown $p | Should -Be 'Mango,Apple,Berry'
            $script:did[-1] | Should -BeLike 'says: Uninstalled: Zebra.*open elsewhere*'
        }
        It 'tells two apps with the same name apart' {
            $s = Read-UnusedAppsState $LogRoot
            $s.Apps[2].Name = 'Zebra'             # was Mango
            Save-UnusedAppsState $LogRoot $s
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 1; Invoke-Click $p.Uninstall
            $script:did[1] | Should -Be 'uninstall: Mango.exe /remove'
        }
        It 'leaves the ticked ones out of the list' {
            $p = Show-Page (New-Page UnusedApps)
            $p.Sort(0, $false); Set-ShownTicks $p 1, 3; Invoke-Click $p.Ignore
            $script:did[0] | Should -BeIn @('UnusedAppsIgnore + Berry,Zebra', 'UnusedAppsIgnore + Zebra,Berry')
            $script:did[1] | Should -BeLike "says: Left out of the list from now on: *Berry*.`n`nTo list them again, take them out of `"$(Get-SettingTitle 'UnusedAppsIgnore')`" in the settings (Health checks)."
            Get-Shown $p | Should -Be 'Apple,Mango'
            @((Read-UnusedAppsState $LogRoot).Apps).Count | Should -Be 2
        }
        It 'leaves nothing out when the settings cannot be saved' {
            Mock Add-LocalSettingItems { throw 'no room' }
            $p = Show-Page (New-Page UnusedApps)
            Set-ShownTicks $p 0; Invoke-Click $p.Ignore
            $script:did | Should -Be @("says: Couldn't save the settings: no room")
            Get-Shown $p | Should -Be 'Zebra,Mango,Apple,Berry'
        }
        It 'waits for the uninstaller and for the copy of itself it goes on in, and cannot be closed meanwhile' {
            $wait = [UpdateWindowsApp.UnusedAppsPage]::Between
            [UpdateWindowsApp.UnusedAppsPage]::Between = [timespan]::FromMilliseconds(50)
            $info = New-Object Diagnostics.ProcessStartInfo 'cmd.exe', '/c exit'
            $info.UseShellExecute = $false; $info.CreateNoWindow = $true
            $Tools::Run = { param($File) $script:did += "uninstall: $File"; [Diagnostics.Process]::Start($info) }
            $script:looked = 0
            Mock Get-CimInstance {
                $script:looked++
                $script:open = @($script:page.Stays, $script:page.IsBusy, (Wait-App $script:window.TryClose()))
                if ($script:looked -ge 2) { Remove-Item "$LogRoot\Zebra.key" }
                [pscustomobject]@{ ProcessId = 1 }
            } -ParameterFilter { $ClassName -eq 'Win32_Process' }
            try {
                $p = Show-Page (New-Page UnusedApps)
                Set-ShownTicks $p 0; Invoke-Click $p.Uninstall
            } finally { [UpdateWindowsApp.UnusedAppsPage]::Between = $wait }
            $script:looked | Should -Be 2
            $script:open | Should -Be @($true, $true, $false)
            $script:did[-1] | Should -Be 'says: Uninstalled: Zebra.'
        }
    }

    It 'an uninstaller goes on: a copy of itself <Copy>, the app still there <There>' -ForEach @(
        @{ Copy = $true; There = $true; GoesOn = $true }, @{ Copy = $false; There = $true; GoesOn = $false }, @{ Copy = $true; There = $false; GoesOn = $false }
    ) {
        Mock Get-CurrentUninstall { if ($There) { @{ Text = 'x.exe' } } }
        Mock Get-CimInstance { if ($Copy -and $Filter -eq 'ParentProcessId=42') { [pscustomobject]@{ ProcessId = 1 } } }
        Test-UninstallGoesOn ([pscustomobject]@{ Name = 'A' }) 42 | Should -Be $GoesOn
    }

    Context 'going back to an older version' {
        BeforeEach {
            $dir = Join-Path $LogRoot 'App lists\2026-12\2026-12-04_030000'
            New-Item -ItemType Directory -Force -Path "$dir\before", "$dir\after", "$LogRoot\App lists\2026-12\2026-12-05_030000\before", "$LogRoot\App lists\2026-12\2026-12-05_030000\after" | Out-Null
            Set-Content "$dir\before\npm-global.json" '{"dependencies":{"aa":{"version":"1.0.0"},"bb":{"version":"2.0.0"},"cc":{"version":"3.0.0"}}}'
            Set-Content "$dir\after\npm-global.json" '{"dependencies":{"aa":{"version":"1.1.0"},"bb":{"version":"2.1.0"},"cc":{"version":"3.1.0"}}}'
            Set-Content "$dir\before\installed-programs.csv" "`"DisplayName`",`"DisplayVersion`"`n`"App`",`"1`""
            Set-Content "$dir\after\installed-programs.csv" "`"DisplayName`",`"DisplayVersion`"`n`"App`",`"2`"`n`"Fresh`",`"1`""
        }
        It 'shows what a run changed, the ones that can go back first' {
            $p = Show-Page (New-Page Undo)
            $p.RunBox.SelectedItem | Should -Be '2026-12-05 03:00'
            $p.Empty.Text | Should -Be 'Nothing changed version in the run on 2026-12-05 03:00.'
            $p.RunBox.SelectedIndex = 1; Wait-Page
            $p.List.Items[0].Cells | Should -Be @('aa', 'npm', '1.0.0', '1.1.0', 'Yes')
            $p.Rows[3].Cells[4] | Should -BeIn @('No older version available', 'No, it was new')
            @($p.Rows | Where-Object { $_.Tone -eq 'Dim' }).Count | Should -Be 2
            $p.Summary.Text | Should -Be '5 changes in the run on 2026-12-04 03:00; 3 can go back to the version from before. If an update broke something, pick it and press Go back.'
            $p.Go.IsEnabled | Should -BeFalse
            $p.SelectedRow = $p.Rows[0]
            $p.Go.IsEnabled | Should -BeTrue
            $p.Count.Text | Should -Be 'aa, back to 1.0.0'
            $p.SelectedRow = $p.Rows | Where-Object { $_.Cells[0] -eq 'App' }
            $p.Go.IsEnabled | Should -BeFalse
            $p.Count.Text | Should -Be "App can't go back from here"
        }
        It 'goes back to the version of the row picked, asking first, and keeps it there if ticked' {
            $p = Show-Page (New-Page Undo @{ Run = '2026-12-04 03:00'; Name = 'BB' })
            $p.SelectedRow.Cells[0] | Should -Be 'bb'    # picked by the link from the report
            $p.Sort(0, $true)                            # Fresh, cc, bb, App, aa
            $p.SelectedRow.Cells[0] | Should -Be 'bb'
            $script:answer = 'No'; Invoke-Click $p.Go
            $script:did | Should -BeNullOrEmpty
            $script:answer = 'Yes'; Invoke-Click $p.Go
            $script:command[1..3] | Should -Be @('Going back to bb 2.0.0', 'npm install -g bb@2.0.0', 'bb 2.0.0 is back. Later runs keep it at that version.')
            $p.SelectedRow = $p.List.Items[1]; $p.Keep.IsChecked = $false
            Invoke-Click $p.Go
            $script:questions[0] | Should -Be "Put bb back to 2.0.0?`n`nThis runs:`nnpm install -g bb@2.0.0`n`nLater runs then keep it at that version."
            $script:questions[2] | Should -Be "Put cc back to 3.0.0?`n`nThis runs:`nnpm install -g cc@3.0.0"
            @($script:did | Where-Object { $_ -notlike 'says*' }) | Should -Be @('restore point: going back to bb 2.0.0', 'run: npm install -g bb@2.0.0', 'KeepPackages + bb', 'restore point: going back to cc 3.0.0', 'run: npm install -g cc@3.0.0')
            @($script:did | Where-Object { $_ -like 'says*' }) | Should -Be @("says: Later runs keep bb 2.0.0. To let it update again, take it out of '$(Get-SettingTitle 'KeepPackages')' in the settings (What gets updated).")
        }
        It 'keeps it at that version only when it went back, or still goes: well <Well>, goes on <GoesOn>' -ForEach @(@{ Well = $false; GoesOn = $false; Kept = 0 }, @{ Well = $false; GoesOn = $true; Kept = 1 }) {
            $script:well = $Well; $script:goesOn = $GoesOn
            $p = Show-Page (New-Page Undo @{ Run = '2026-12-04 03:00'; Name = 'bb' })
            Invoke-Click $p.Go
            @($script:did | Where-Object { $_ -like 'KeepPackages*' }).Count | Should -Be $Kept
        }
        It 'answers for winget what nobody can answer there' {
            Mock Get-RunAppChanges { [pscustomobject]@{ List = 'winget'; Name = 'A.B'; Before = '1'; After = '2' } }
            $p = Show-Page (New-Page Undo @{ Name = 'A.B' })
            $p.Keep.IsChecked = $false
            Invoke-Click $p.Go
            $script:did[1] | Should -Be 'run: winget install --id A.B --version 1 --exact --force --accept-package-agreements --accept-source-agreements --disable-interactivity'
        }
        It "doesn't show another run's changes when those of the one picked cannot be read" {
            $p = Show-Page (New-Page Undo @{ Run = '2026-12-04 03:00' })
            $p.SelectedRow = $p.Rows[0]
            Mock Get-RunAppChanges { throw 'no luck' }
            $p.RunBox.SelectedIndex = 0; Wait-Page
            $p.Rows.Count | Should -Be 0
            $p.Go.IsEnabled | Should -BeFalse
            $script:did | Should -BeLike "says: That didn't finish: no luck*"
            Remove-Item (Join-Path $LogRoot 'window-errors.log')
        }
    }

    Context 'reports, runs and logs' {
        It 'offers the runs to compare, the last two picked, and opens the page' {
            Mock Get-RunHistory { '2026-12-01 03:00', '2026-12-04 03:00', '2026-12-03 03:00', '2026-12-04 03:00' | ForEach-Object { [pscustomobject]@{ Run = $_; Step = 'x' } } }
            Mock Write-RunComparePage { $script:did += "compare: $RunA, $RunB"; if ($RunA -eq '2026-12-01 03:00') { throw 'no luck' }; Set-Content "$LogRoot\Compare.html" 'x'; "$LogRoot\Compare.html" }
            $p = Show-Page (New-Page Compare)
            $p.First.SelectedItem | Should -Be '2026-12-03 03:00'
            $p.Second.SelectedItem | Should -Be '2026-12-04 03:00'
            $p.CompareButton.IsDefault | Should -BeTrue
            $p.CloseButton.IsCancel | Should -BeTrue
            Invoke-Click $p.CompareButton
            $p.First.SelectedIndex = 0; Invoke-Click $p.CompareButton
            $p.First.SelectedIndex = 2; Invoke-Click $p.CompareButton
            $script:did | Should -Be @('compare: 2026-12-03 03:00, 2026-12-04 03:00', "opens: $LogRoot\Compare.html", 'says: Pick two different runs.', 'compare: 2026-12-01 03:00, 2026-12-04 03:00', "says: Couldn't compare them: no luck")
        }
        It 'opens the list of reports before it has looked for them, and opens the one picked' {
            New-Item -ItemType Directory -Force "$LogRoot\Report\2026-12" | Out-Null
            foreach ($d in '03', '04') { Set-Content "$LogRoot\Report\2026-12\2026-12-${d}_030000.html" 'x' }
            Mock Get-RunHistory { [pscustomobject]@{ Run = '2026-12-03 03:00'; Step = 'x'; Status = 'FAILED' } }
            $p = New-Page AllReports
            $p.Rows.Count | Should -Be 0
            $p.Empty.Text | Should -Be 'Looking for the reports...'
            [void](Show-Page $p)
            Get-Shown $p | Should -Be '4 December 2026, 03:00,3 December 2026, 03:00'
            $p.Rows[1].Cells[1] | Should -Be '1 failed'
            $p.Rows[1].Tone | Should -Be 'Bad'
            $p.OpenButton.IsEnabled | Should -BeFalse
            $p.OpenButton.IsDefault | Should -BeTrue
            $p.Sort(0, $false); $p.SelectedRow = $p.List.Items[0]
            Invoke-Click $p.OpenButton
            Remove-Item "$LogRoot\Report" -Recurse
            Invoke-Click $p.OpenButton
            $script:did | Should -Be @("opens: $LogRoot\Report\2026-12\2026-12-03_030000.html", "says: It's no longer there: $LogRoot\Report\2026-12\2026-12-03_030000.html")
            Close-Page
            (Show-Page (New-Page AllReports)).Empty.Text | Should -Be 'No reports yet. The next run writes the first one.'
        }
        It "offers a run's lists to install from, all ticked, and installs only from the ticked ones, after asking" {
            foreach ($x in @(@('2026-12-04_030000', 'newer', 'after'), @('2026-12-03_030000', 'older', 'before'))) {
                $dir = Join-Path $LogRoot "App lists\2026-12\$($x[0])\$($x[2])"
                New-Item -ItemType Directory -Force $dir | Out-Null
                Set-Content "$dir\npm-global.json" "{`"dependencies`":{`"$($x[1])`":{`"version`":`"1.0.0`"}}}"
                Set-Content "$dir\pip-3.12.txt" "requests==2.31.0`n-odd==1"
            }
            $p = Show-Page (New-Page Reinstall)
            @($p.Sources.Children | ForEach-Object { $_.Content.Text }) | Should -Be @('Node.js tools (npm): 1', 'Python 3.12 packages (pip): 1 (1 left out: odd names)')
            # All of it can be read in the narrow column, and by a screen reader.
            $box = $p.Sources.Children[1]
            "$($box.Content.TextWrapping) $([Windows.Automation.AutomationProperties]::GetName($box))" | Should -Be 'Wrap Python 3.12 packages (pip): 1 (1 left out: odd names)'
            $box.ActualHeight | Should -BeGreaterThan $p.Sources.Children[0].ActualHeight
            $p.Text.Text | Should -Be "# npm`r`nnpm install -g newer`r`n# pip (Python 3.12)`r`npy -3.12 -m pip install requests"
            $p.Count.Text | Should -Be '2 of 2 lists ticked'
            Invoke-Tick $p.Sources.Children[0] $false
            $p.Text.Text | Should -Be "# pip (Python 3.12)`r`npy -3.12 -m pip install requests"
            Invoke-Tick $p.Sources.Children[1] $false
            $p.Count.Text | Should -Be '0 of 2 lists ticked'
            $p.Install.IsEnabled | Should -BeFalse
            $p.RunBox.SelectedIndex = 1; Wait-Page
            Invoke-Tick $p.Same $true
            $p.Install.IsEnabled | Should -BeTrue
            Invoke-Tick $p.Sources.Children[1] $false
            $script:answer = 'No'; Invoke-Click $p.Install
            $script:did | Should -BeNullOrEmpty
            $script:answer = 'Yes'; Invoke-Click $p.Install
            $script:questions | Should -HaveCount 2
            $script:questions[0] | Should -BeLike 'Install everything in the ticked lists?*'
            $script:did | Should -Be @("run: # npm`nnpm install -g older@1.0.0")
        }
        It "shows a step's log by day, filtered, and follows what is picked" {
            foreach ($x in @(@('npm', '2026-12-04', 'npm new'), @('npm', '2026-12-03', 'npm old'), @('winget apps', '2026-12-04', "winget one`nWARNING: two`nthree"))) {
                New-Item -ItemType Directory -Force "$LogRoot\$($x[0])\2026-12" | Out-Null
                Set-Content "$LogRoot\$($x[0])\2026-12\$($x[1]).log" $x[2]
            }
            Mock Get-StepNames { 'npm', 'Disk cleanup' }
            $p = New-Page Log @{ Step = 'winget apps' }
            "$($p.Again.Visibility)" | Should -Be 'Collapsed'    # found out once it's drawn
            [void](Show-Page $p)
            $p.Steps.SelectedItem | Should -Be 'winget apps'
            $p.Text.Text | Should -Be "winget one`r`nWARNING: two`r`nthree"
            $p.Count.Text | Should -Be '3 lines'
            "$($p.Again.Visibility)" | Should -Be 'Collapsed'
            $p.Filter.Text = 'TWO'
            $p.Text.Text | Should -Be 'WARNING: two'
            $p.Count.Text | Should -Be '1 of 3 lines'
            $p.Filter.Text = 'nowhere'; $p.Count.Text | Should -Be 'None of the 3 lines has that'
            $p.Filter.Text = ''
            $p.Steps.SelectedItem = 'npm'
            @($p.Files.Items) | Should -Be @('2026-12-04', '2026-12-03')
            $p.Text.Text | Should -Be 'npm new'
            "$($p.Again.Visibility)" | Should -Be 'Visible'
            $p.Files.SelectedItem = '2026-12-03'
            $p.Text.Text | Should -Be 'npm old'
            Mock Start-App { $script:did += "start: $Root $($Options -join ' ')" }
            Invoke-Click $p.Again
            $script:did | Should -Be @("start: $RepoRoot -Window Run -Only npm")
            Close-Page
            # Without a step: the first one. A step without a log: a message, not another step's log.
            (New-Page Log).Steps.SelectedItem | Should -Be 'npm'
            New-Page Log @{ Step = 'Backups' } | Should -Be 'There is no log for Backups any more. Old ones are zipped or deleted after some months (settings, Reports and alerts).'
        }
        It "opens a log at its last run's first warning, and has a button to where that is fixed" {
            New-Item -ItemType Directory -Force "$LogRoot\Backups\2026-12" | Out-Null
            $lines = @('===== Run started 1', 'WARNING: old') + @(1..200 | ForEach-Object { "a$_" }) + @('===== Run started 2') + @(1..200 | ForEach-Object { "b$_" }) + @('WARNING: new') + @(1..200 | ForEach-Object { "c$_" })
            Set-Content "$LogRoot\Backups\2026-12\2026-12-04.log" $lines
            Mock Get-StepNames { }
            $p = Show-Page (New-Page Log)
            $p.Text.GetFirstVisibleLineIndex() | Should -Be ([array]::IndexOf($lines, 'WARNING: new'))
            "$($p.Fix.Visibility)" | Should -Be 'Visible'
            $p.Fix.Content | Should -Be $StepFixes['Backups'][0]
            Invoke-Click $p.Fix
            $script:did | Should -Be @("opens: $($StepFixes['Backups'][1])")
        }
    }

    Context 'opened without administrator rights' {
        BeforeAll { $start = [UpdateWindowsApp.AsAdmin]::Start }
        BeforeEach {
            $App::Admin = New-TestAnswer $false
            $script:allow = $true; $script:asAdmin = @()
            [UpdateWindowsApp.AsAdmin]::Start = { $script:asAdmin += , $args[0]; [Threading.Tasks.Task]::FromResult([bool]$script:allow) }
            Mock Get-StartupApps {
                @{ Key = 'mine'; Name = 'Mine'; Where = 'Run (you)'; Command = 'a'; Enabled = $true; Switch = @{ Hive = 'HKCU' } }
                @{ Key = 'all'; Name = 'Everyone'; Where = 'Run (all users)'; Command = 'b'; Enabled = $true; Switch = @{ Hive = 'HKLM' } }
                @{ Key = 'task'; Name = 'Task'; Where = 'Scheduled task'; Command = 'c'; Enabled = $false; Switch = @{ TaskName = 'Task' } }
            }
            Mock Set-StartupAppEnabled { $script:did += "$($App.Name): $Enabled" }
            function Open-Startup($Pick = @{}) { $p = New-Page StartupApps $Pick; $p.Entry = 'startup'; Show-Page $p }
        }
        AfterEach { $App::Admin = New-TestAnswer $true }
        AfterAll { [UpdateWindowsApp.AsAdmin]::Start = $start }
        It 'switches what starts only for you without a question' {
            $p = Open-Startup
            ($p.Rows | Where-Object { $_.Cells[0] -eq 'Mine' }).Ticked = $false
            Invoke-Click $p.ApplyButton
            $asAdmin.Count | Should -Be 0
            $did[0] | Should -Be 'Mine: False'
        }
        It 'asks for what starts for everyone, keeps the switches after a No, and brings them over after a Yes' {
            $p = Open-Startup
            foreach ($r in $p.Rows) { $r.Ticked = -not $r.Ticked }
            $script:allow = $false
            Invoke-Click $p.ApplyButton
            "$($asAdmin.Count) $($did.Count) $($p.IsGone) $($p.Changes.Count)" | Should -Be '1 0 False 3'
            $script:allow = $true
            Invoke-Click $p.ApplyButton
            $p.IsGone | Should -BeTrue
            $questions.Count | Should -Be 0   # about the changes: they are in the other window
            $script:window = $null
            # There: the same switches, and nothing is done before Apply.
            $App::Admin = New-TestAnswer $true
            $o = $asAdmin[1]; $o[-2] | Should -Be '-Place'   # (Launcher.cs takes that)
            $wish = [UpdateWindowsApp.Wish]::Of($o[0..($o.Count - 3)])
            $p = Open-Startup @{ Ticks = $wish.Pick.Ticks; Again = $true }
            "$($wish.Key) $($p.Changes.Count) $($did.Count)" | Should -Be 'startup 3 0'
            $p.CountNote.Text | Should -Be 'Windows gave permission. Press Apply to go on.'
            Invoke-Click $p.ApplyButton
            @($did | Where-Object { $_ -notlike 'says*' } | Sort-Object) | Should -Be @('Everyone: False', 'Mine: False', 'Task: True')
        }
    }

    Context 'tips, suggestions and ads' {
        BeforeEach {
            $script:on = [ordered]@{ start = $true; lock = $true; ads = $false }; $script:refuse = $null
            Mock Test-OtherAccount { $false }
            Mock Get-QuietSwitches { foreach ($k in $script:on.Keys) { [pscustomobject]@{ Key = $k; Name = "The $k"; Where = 'Start'; What = 'x'; Enabled = $script:on[$k] } } }
            Mock Set-QuietSwitch { if ($script:refuse -eq $Key) { throw 'no rights' }; $script:did += "${Key}: $Enabled"; $script:on[$Key] = $Enabled }
        }
        It 'switches only what was changed, after Apply' {
            $p = Show-Page (New-Page Quiet)
            Get-Shown $p | Should -Be 'The start,The lock,The ads'
            $p.Summary.Text | Should -BeLike 'Windows shows 2 of these 3 to you.*'
            $p.ApplyButton.IsEnabled | Should -BeFalse
            Invoke-Click $p.AllOff
            $p.Count.Text | Should -Be '2 changes to apply'
            $did.Count | Should -Be 0
            Invoke-Click $p.ApplyButton
            $did | Should -Be 'start: False', 'lock: False', 'says: Switched 2. Some of it only shows after you sign in again.'
            $p.Summary.Text | Should -Be 'All of these are off.'
            "$($p.AllOff.IsEnabled) $($p.ApplyButton.IsEnabled)" | Should -Be 'False False'
        }
        It 'says what failed, and asks about changes that are not applied' {
            $p = Show-Page (New-Page Quiet)
            $script:refuse = 'lock'
            $p.TickAll($false)
            Invoke-Click $p.ApplyButton
            $did[-1] | Should -Be "says: Switched 1. Some of it only shows after you sign in again.`n`nCouldn't switch:`nThe lock: no rights"
            $p.TickAll($false); $script:answer = 'Cancel'
            Wait-App $script:window.TryClose() | Should -BeFalse
            $questions | Should -Be "Apply your changes?`n`n1 change not applied yet."
        }
        It 'does not switch them for another account' { Mock Test-OtherAccount { $true }; New-Page Quiet | Should -BeLike "You opened this with another account's password*" }
    }

    Context 'picking apps to update' {
        BeforeEach {
            $startWas = $App::Start; $lockWas = [UpdateWindowsApp.Runs]::LockName
            [UpdateWindowsApp.Runs]::LockName = "Local\uw-pick-$(Get-Random)"
            $App::Start = { param($Options) $script:did += "starts: $($Options -join ' ')" }
            $Run.Settings.WingetExclude = @('Left.Alone', ' ')
            Mock Get-AppUpdates { $script:left = @($LeaveOut) -join ','; [pscustomobject]@{ Id = 'Foo.Bar'; Name = 'Foo'; Version = '1'; Available = '2' }; [pscustomobject]@{ Id = 'Baz.Qux'; Name = 'Baz'; Version = '2'; Available = '3' }; [pscustomobject]@{ Id = 'odd,id'; Name = 'Odd'; Version = '1'; Available = '2' } }
        }
        AfterEach { $App::Start = $startWas; [UpdateWindowsApp.Runs]::LockName = $lockWas; $Run.Settings.WingetExclude = @() }
        It 'updates only the ticked ones, once' {
            $p = Show-Page (New-Page PickApps)
            $left | Should -Be 'Left.Alone'
            Get-Shown $p | Should -Be 'Baz,Foo,Odd'
            $p.Summary.Text | Should -BeLike '3 apps have an update.*'
            $p.UpdateButton.IsEnabled | Should -BeFalse
            $p.TickAll($true)
            Invoke-Click $p.UpdateButton
            $did | Should -Be 'starts: -Window Run -Apps "Baz.Qux,Foo.Bar"'
            $p.UpdateButton.IsEnabled | Should -BeFalse
            $p.CountNote.Text | Should -BeLike '*Press Look again*'
        }
        It 'starts nothing beside a run' {
            $p = Show-Page (New-Page PickApps)
            $lock = New-Object Threading.Mutex $false, ([UpdateWindowsApp.Runs]::LockName)
            try { Set-ShownTicks $p 0; Invoke-Click $p.UpdateButton } finally { $lock.Dispose() }
            $did | Should -Be 'says: A run is going on. Update these once it has finished.'
            $p.Ticked.Count | Should -Be 1
        }
        It 'says when there is nothing, or why it cannot tell, and looks again' {
            Mock Get-AppUpdates { throw "winget couldn't list the updates." }
            $p = Show-Page (New-Page PickApps)
            $p.Empty.Text | Should -Be "Winget couldn't list the updates."
            Mock Get-AppUpdates { }
            Invoke-Click $p.Again
            $p.Empty.Text | Should -Be 'Every app that winget knows is up to date.'
        }
    }

    Context 'what starts with Windows' {
        BeforeEach {
            $script:on = @{ Steam = $true; Alpha = $true; OneDrive = $false }
            Mock Get-StartupApps { foreach ($n in 'Steam', 'Alpha', 'OneDrive') { @{ Name = $n; Where = 'Run (you)'; Command = "$n.exe"; Enabled = $script:on[$n] } } }
            Mock Set-StartupAppEnabled { $script:did += "$($App.Name): $Enabled"; if ($script:refuse -eq $App.Name) { throw 'no rights' }; $script:on[$App.Name] = $Enabled }
            $script:refuse = $null
        }
        It 'says what failed, also when the list cannot be read again' {
            $p = New-Page StartupApps
            [void](Show-Page $p)
            $script:refuse = 'Alpha'
            Mock Get-StartupApps { throw 'no list' }
            $p.Rows[0].Ticked = $false
            Invoke-Click $p.ApplyButton
            $script:did[-1] | Should -Be "says: Nothing was switched.`n`nCouldn't switch:`nAlpha: no rights`n(looking again) no list"
        }
        It 'switches only what was changed' {
            $p = New-Page StartupApps
            $p.Rows.Count | Should -Be 0
            $p.Empty.Text | Should -Be 'Looking at what starts with Windows...'
            [void](Show-Page $p)
            Get-Shown $p | Should -Be 'Alpha,Steam,OneDrive'
            $p.Summary.Text | Should -BeLike '2 of the 3 listed here start with Windows. Switch off*'
            $p.Rows[0].Cells[1] | Should -Be 'Only you'
            $p.ApplyButton.IsEnabled | Should -BeFalse
            $p.Sort(0, $true)                     # Steam, OneDrive, Alpha
            $p.List.Items[0].Ticked = $false
            $p.Count.Text | Should -Be '1 change to apply'
            $p.CountNote.Text | Should -Be 'Nothing changes before you press Apply.'
            $p.List.Items[1].Ticked = $true
            Invoke-Click $p.ApplyButton
            @($p.List.Items | ForEach-Object Ticked) | Should -Be @($false, $true, $true)
            $p.ApplyButton.IsEnabled | Should -BeFalse
            $p.List.Items[2].Ticked = $false
            Invoke-Click $p.ApplyButton
            @($script:did | Where-Object { $_ -notlike 'says*' } | Sort-Object) | Should -Be @('Alpha: False', 'OneDrive: True', 'Steam: False')
            @($script:did | Where-Object { $_ -like 'says*' }) | Should -Be @('says: Switched 2 apps. It counts from the next sign-in.', 'says: Switched 1 app. It counts from the next sign-in.')
        }
        It 'says where each is set as before' {
            foreach ($w in 'Run (you)', 'Run (all users)', 'Run (all users, 32-bit)', 'Startup folder (you)', 'Startup folder (all users)', 'Scheduled task') { [UpdateWindowsApp.StartupAppsPage]::Where($w) | Should -Be (Format-StartupWhere $w) }
        }
        It 'asks once about switches that are not applied yet: <Answer>' -ForEach @(
            @{ Answer = 'Cancel'; Applied = 0; Left = $false; Refuse = $null }
            @{ Answer = 'No'; Applied = 0; Left = $true; Refuse = $null }
            @{ Answer = 'Yes'; Applied = 1; Left = $true; Refuse = $null }
            @{ Answer = 'Yes'; Applied = 1; Left = $false; Refuse = 'Alpha' }
        ) {
            $script:answer = $Answer; $script:refuse = $Refuse
            $p = Show-Page (New-Page StartupApps)
            $p.Rows[0].Ticked = $false
            Wait-App $script:window.TryClose() | Should -Be $Left
            $script:questions | Should -Be @("Apply your changes?`n`n1 change not applied yet.")
            @($script:did | Where-Object { $_ -eq 'Alpha: False' }).Count | Should -Be $Applied
            if ($Refuse) { $script:did[-1] | Should -Be "says: Nothing was switched.`n`nCouldn't switch:`nAlpha: no rights" }
        }
        It 'asks nothing when nothing was switched' {
            [void](Show-Page (New-Page StartupApps))
            Wait-App $script:window.TryClose() | Should -BeTrue
            $script:questions | Should -BeNullOrEmpty
        }
    }

    Context 'extra steps' {
        BeforeEach {
            Set-Content "$LogRoot\tools.ps1" "@{ Name = 'Scoop apps'; Help = 'Programs' }`n@{ Name = 'Bun'; Help = 'Bun'; Note = 'Mind' }`n@{ Name = 'Deno'; Help = 'Deno' }`n@{ Name = 'Conda'; Help = 'Conda' }`n@{ Name = 'Taken'; Help = 'x' }"
            $KnownToolsPath = "$LogRoot\tools.ps1"
            Mock Get-AllSteps { @{ Name = 'Taken' }, @{ Name = 'Deno'; Extra = $true } }
            Mock Find-KnownTools { $script:found }
            $script:found = 'Scoop apps', 'Bun', 'Taken'
            $extra = $Run.Settings.ExtraSteps
        }
        AfterEach { $Run.Settings.ExtraSteps = $extra }
        It 'lists what is found or switched on, saves what is switched, and keeps names it does not list' {
            $Run.Settings.ExtraSteps = @('Deno', 'Typed by hand')
            $p = New-Page ExtraSteps
            $p.Empty.Text | Should -Be 'Looking at what this PC has...'
            [void](Show-Page $p)
            @($p.Rows | ForEach-Object { "$($_.Cells[0]) $($_.Ticked)" }) | Should -Be @('Scoop apps False', 'Bun False', 'Deno True')
            $p.Rows[2].Cells[1] | Should -Be 'Deno (not found on this PC now)'
            $p.Rows[1].Tip | Should -Be 'Bun. Mind'
            $p.ApplyButton.IsEnabled | Should -BeFalse
            $p.Rows[0].Ticked = $true; $p.Rows[2].Ticked = $false
            $p.Count.Text | Should -Be '2 changes to apply'
            Invoke-Click $p.ApplyButton
            $script:did | Should -Be @('ExtraSteps + Typed by hand,Scoop apps', 'says: Saved 2 changes. It counts from the next run.')
            $Run.Settings.ExtraSteps | Should -Be @('Typed by hand', 'Scoop apps')
            @($p.Rows | ForEach-Object { "$($_.Cells[0]) $($_.Ticked)" }) | Should -Be @('Scoop apps True', 'Bun False')
            $p.Changes | Should -Be 0
        }
        It 'says when there is nothing more, and when they cannot be saved' {
            $p = Show-Page (New-Page ExtraSteps)
            Mock Add-LocalSettingItems { throw 'no room' }
            $p.Rows[0].Ticked = $true
            Wait-App $script:window.TryClose() | Should -BeFalse
            $script:did | Should -Be @("says: Couldn't save the settings: no room")
            $p.Changes | Should -Be 1
            Close-Page
            $script:found = @()
            $p = Show-Page (New-Page ExtraSteps)
            $p.Empty.Text | Should -BeLike 'Nothing more*'
            $p.Summary.Text | Should -Be ''
        }
    }

    Context 'programs to update yourself' {
        It 'lists them, and opens only a real page' {
            Mock Get-UnmanagedPrograms { [pscustomobject]@{ Name = 'A'; Version = '1'; Publisher = 'P'; Site = 'https://www.example.com/x' }, [pscustomobject]@{ Name = 'B'; Version = ''; Publisher = ''; Site = '' }, [pscustomobject]@{ Name = 'C'; Version = ''; Publisher = ''; Site = 'file:///c:/x.exe' } }
            $p = New-Page Unmanaged
            $p.Empty.Text | Should -Be 'Asking winget what it knows. This takes a few seconds...'
            $p.Site.IsEnabled | Should -BeFalse
            [void](Show-Page $p)
            $p.Summary.Text | Should -BeLike "Runs can't update these 3 programs: winget*"
            $p.Rows[0].Cells[3] | Should -Be 'example.com'
            $p.SelectedRow = $p.Rows[1]; $p.Site.IsEnabled | Should -BeFalse
            foreach ($i in 2, 0) { $p.SelectedRow = $p.Rows[$i]; $p.Site.IsEnabled | Should -BeTrue; Invoke-Click $p.Site }
            $script:did | Should -Be @('opens: https://www.example.com/x')
        }
        It 'says when there is nothing, or when it could not look' {
            Mock Get-UnmanagedPrograms { }
            (Show-Page (New-Page Unmanaged)).Empty.Text | Should -Be 'Nothing here: runs can update every program they found.'
            Close-Page
            Mock Get-UnmanagedPrograms { throw 'no winget' }
            (Show-Page (New-Page Unmanaged)).Empty.Text | Should -Be "Couldn't look: no winget"
        }
    }

    Context 'old drivers' {
        It 'removes the ticked versions, and keeps the ones Windows refuses' {
            Mock Get-OldDrivers {
                foreach ($d in @(@('oem1.inf', 'net.inf', '10.0', 1), @('oem2.inf', 'net.inf', '9.0', 3), @('oem3.inf', 'gpu.inf', '31.0', 2), @('oem4.inf', 'bt.inf', '2.0', 4))) {
                    [pscustomobject]@{ Published = $d[0]; Name = $d[1]; Version = $d[2]; Date = [datetime]'2025-01-01'; Class = 'Display'; Provider = 'x'; Bytes = $d[3] * 1GB }
                }
            }
            Mock Remove-DriverPackage { $script:did += "remove: $Published $($script:page.Stays)"; if ($Published -eq 'oem4.inf') { 'in use' } }
            $p = New-Page OldDrivers
            $p.Empty.Text | Should -Be 'Looking at the drivers Windows has. This takes a few seconds...'
            [void](Show-Page $p)
            $p.Rows[0].Cells | Should -Be @('net.inf', '10.0', '1 January 2025', 'Graphics', (Format-Size 1GB), 'x')
            $p.Ticked.Count | Should -Be 0
            $p.Summary.Text | Should -BeLike "4 old versions of drivers that have a newer one installed, $(Format-Size 10GB) in all.*"
            $p.Count.Text | Should -Be '0 drivers ticked'
            $p.Sort(1, $false)                    # by version: bt 2.0, net 9.0, net 10.0, gpu 31.0
            Get-Shown $p 1 | Should -Be '2.0,9.0,10.0,31.0'
            Set-ShownTicks $p 0, 1
            Invoke-Click $p.RemoveButton
            Get-Shown $p | Should -Be 'bt.inf,net.inf,gpu.inf'
            Set-ShownTicks $p 1                   # net 10.0
            $script:answer = 'No'; Invoke-Click $p.RemoveButton
            $script:answer = 'Yes'; Invoke-Click $p.RemoveButton
            Get-Shown $p | Should -Be 'bt.inf,gpu.inf'
            $script:questions | Should -HaveCount 3
            $script:questions[0] | Should -Be "Remove 2 old driver versions ($(Format-Size 7GB))?`n`nThis can't be undone from here. The two newest versions of each stay, so a device can still go back one version."
            @($script:did | Where-Object { $_ -notlike 'says*' }) | Should -Be @('restore point: removing old driver versions', 'remove: oem2.inf True', 'remove: oem4.inf True', 'restore point: removing old driver versions', 'remove: oem1.inf True')
            @($script:did | Where-Object { $_ -like 'says*' })[0] | Should -Be "says: Removed 1, freeing $(Format-Size 3GB).`n`nKept (still in use, or refused):`nbt.inf 2.0: in use"
        }
        It 'says when the drivers cannot be read, and when there are none' {
            Mock Get-OldDrivers { throw 'The requested operation requires elevation.' }
            $p = Show-Page (New-Page OldDrivers)
            $p.Empty.Text | Should -Be "Couldn't read the list of drivers: The requested operation requires elevation."
            Close-Page
            Mock Get-OldDrivers { }
            $p = Show-Page (New-Page OldDrivers)
            $p.Empty.Text | Should -BeLike 'No old driver versions.*'
            $p.RemoveButton.IsEnabled | Should -BeFalse
        }
        It 'calls the kinds of devices as before' {
            foreach ($k in 'Display', 'Net', 'MEDIA', 'HIDClass', 'USB', 'System', 'Bluetooth') { [UpdateWindowsApp.OldDriversPage]::Kind($k) | Should -Be (Format-DriverClass $k) }
        }
    }

    Context 'biggest files' {
        It 'looks at the drive picked, and opens the folder of the file picked, also after sorting' {
            Mock Get-BiggestFiles { $script:did += "look: $Root $SkipApps"; if ($Root -eq 'Y:\') { [pscustomobject]@{ Path = "${Root}a\small.bin"; Bytes = 1GB; Modified = $null }, [pscustomobject]@{ Path = "${Root}b\big.bin"; Bytes = 20GB; Modified = (Get-Date '2026-01-02') } } }
            $p = Show-Page (New-Object UpdateWindowsApp.BiggestFilesPage (, [string[]]@('X:', 'Y:')))
            $p.Drive.SelectedItem | Should -Be 'X:'
            $p.Empty.Text | Should -Be 'No drive looked at yet: press Look.'
            Invoke-Click $p.Look
            $p.Empty.Text | Should -Be 'No files of 50 MB or more on X:.'
            $p.Drive.SelectedItem = 'Y:'; $p.Skip.IsChecked = $true
            Invoke-Click $p.Look
            $p.Summary.Text | Should -Be "The 2 biggest files on Y: (50 MB or more), $(Format-Size 21GB) in all."
            $p.List.Items[0].Cells | Should -Be @('big.bin', 'Y:\b', (Format-Size 20GB), '2 January 2026')
            $p.OpenButton.IsEnabled | Should -BeFalse
            $p.SelectedRow = $p.List.Items[0]; Invoke-Click $p.OpenButton
            $p.Sort(2, $false)
            $p.SelectedRow = $p.List.Items[0]; Invoke-Click $p.OpenButton
            $script:did | Should -Be @('look: X:\ False', 'look: Y:\ True', "starts: $env:windir\explorer.exe /select,`"Y:\b\big.bin`"", "starts: $env:windir\explorer.exe /select,`"Y:\a\small.bin`"")
        }
        It "offers the PC's drives, Windows' own first" {
            $p = New-Page BiggestFiles
            $p.Drive.SelectedItem | Should -Be $env:SystemDrive
            @($p.Drive.Items) | Should -Be @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } | Sort-Object { $_.DeviceID -ne $env:SystemDrive }, DeviceID | ForEach-Object DeviceID)
        }
    }

    Context 'duplicate files' {
        BeforeEach {
            function Save-Groups($Groups) { Save-StepState 'duplicate-files' ([pscustomobject]@{ Run = '2025-12-04T12:45:00'; Groups = @($Groups | ForEach-Object { [pscustomobject]@{ Bytes = $_[0]; Count = $_.Count - 1; Wasted = $_[0] * ($_.Count - 2); Paths = @($_[1..9] | Where-Object { $_ }) } }) }) }
        }
        It 'lists each copy under its file, none ticked, and different files with the same name apart' {
            Save-Groups @((1GB, 'D:\1\x.mov', 'E:\1\x.mov'), (1GB, 'D:\2\x.mov', 'E:\2\X.MOV'))
            $p = Show-Page (New-Page Duplicates)
            @($p.List.Items.Groups | ForEach-Object { "$($_.Name): $($_.ItemCount)" }) | Should -Be @("2 copies of x.mov, $(Format-Size 1GB) each: 2", "2 copies of x.mov, $(Format-Size 1GB) each (another file, 2): 2")
            $p.Ticked.Count | Should -Be 0
            $p.AllBox | Should -BeNullOrEmpty
            $p.Summary.Text | Should -Be "2 files stored more than once, $(Format-Size 2GB) in extra copies. Found by the run on 4 December 2025 at 12:45. Tick the copies you don't need; one of each has to stay."
            $p.Empty.Text | Should -BeLike "*(`"$(Get-SettingTitle 'DuplicateFilesEveryDays')`" in the settings)."
        }
        It 'sends the ticked copies to the Recycle Bin, but never every copy of a file' {
            Save-Groups @((1GB, 'D:\c\x.mov', 'D:\a\x.mov', 'D:\b\x.mov'), (5GB, 'D:\z\y.iso', 'D:\d\y.iso'))
            Mock Remove-FileToRecycleBin { $script:did += "recycle: $Path"; $script:stays = $script:page.Stays }
            Mock Compare-WithKeptCopy { }
            Mock Select-GroupsWithoutCopy { }     # these files aren't real; the tests below use real ones
            $p = Show-Page (New-Page Duplicates)
            $p.Sort(0, $false)                    # by path: a, b, c (x.mov), d, z (y.iso)
            $script:shown += Get-Shown $p
            Set-ShownTicks $p 3, 4
            $p.Count.Text | Should -Be "2 copies ticked, $(Format-Size 10GB)"
            Invoke-Click $p.RemoveButton          # both copies of y.iso: refused
            Set-ShownTicks $p 0, 3
            Invoke-Click $p.RemoveButton
            $script:shown += Get-Shown $p
            $p.Sort(0, $true)                     # the other way: c, b
            Set-ShownTicks $p 0
            Invoke-Click $p.RemoveButton
            $script:shown += Get-Shown $p
            $script:shown | Should -Be @('D:\a\x.mov,D:\b\x.mov,D:\c\x.mov,D:\d\y.iso,D:\z\y.iso', 'D:\b\x.mov,D:\c\x.mov', '')
            $script:did[0] | Should -BeLike 'says: Leave at least one copy of each file unticked:*y.iso'
            @($script:did | Where-Object { $_ -like 'recycle*' }) | Should -Be @('recycle: D:\a\x.mov', 'recycle: D:\d\y.iso', 'recycle: D:\c\x.mov')
            $script:stays | Should -BeTrue
            $script:questions[0] | Should -Be "Send 2 copies to the Recycle Bin?`n`nYou can get them back from there until it's emptied."
            @((Get-StepState 'duplicate-files').Groups).Count | Should -Be 0
        }
        It 'removes nothing when the page is left while it compares' {
            Save-Groups @(, (1GB, 'D:\a\x.mov', 'D:\b\x.mov'))
            Mock Select-GroupsWithoutCopy { }
            Mock Remove-FileToRecycleBin { $script:did += "recycle: $Path" }
            Mock Compare-WithKeptCopy { $script:left = Wait-App $script:window.TryClose() }
            $p = Show-Page (New-Page Duplicates)
            Set-ShownTicks $p 0; Invoke-Click $p.RemoveButton
            $script:left | Should -BeTrue
            $p.IsGone | Should -BeTrue
            $script:did | Should -BeNullOrEmpty
            @((Get-StepState 'duplicate-files').Groups).Count | Should -Be 1
        }
        Context 'the last copy' {
            BeforeEach {
                $script:copies = @('one.bin', 'two.bin' | ForEach-Object { $f = Join-Path $LogRoot $_; Set-Content $f 'x'; $f })
                Save-Groups @(, (1GB, $script:copies[0], $script:copies[1]))
                Mock Remove-FileToRecycleBin { $script:did += "recycle: $Path"; Remove-Item -LiteralPath $Path }
            }
            It "stays when the copy that's kept turns out to be another file" {
                Set-Content $script:copies[1] 'y'
                $p = Show-Page (New-Page Duplicates)
                Set-ShownTicks $p 0; Invoke-Click $p.RemoveButton
                $script:did | Should -HaveCount 1
                $script:did[0] | Should -BeLike 'says: Sent 0 copies*not the same as the copy you keep*'
                Test-Path $script:copies[0] | Should -BeTrue
                $p.Rows.Count | Should -Be 2
            }
            It 'stays when the list could not be saved: the table drops the pair, and it says so' {
                Mock Save-StepState { throw 'the file is open elsewhere' }
                $p = Show-Page (New-Page Duplicates)
                Set-ShownTicks $p 0
                $row = $p.Rows[1]
                Invoke-Click $p.RemoveButton
                $p.Rows.Count | Should -Be 0
                # Even a row left over from before can't be used to remove the other one.
                $p.SetRows([UpdateWindowsApp.Row[]]@($row)); Set-ShownTicks $p 0
                Invoke-Click $p.RemoveButton
                $script:did[0] | Should -Be "recycle: $($script:copies[0])"
                $script:did[1] | Should -BeLike 'says: Sent 1 copy to the Recycle Bin.*open elsewhere'
                $script:did[2] | Should -BeLike 'says: The list was out of date*'
                Test-Path $script:copies[1] | Should -BeTrue
            }
            It "stays when the copy that's kept isn't on the disk any more" {
                Remove-Item $script:copies[1]
                $p = Show-Page (New-Page Duplicates)
                Set-ShownTicks $p 0; Invoke-Click $p.RemoveButton
                $script:questions | Should -BeNullOrEmpty
                $script:did | Should -HaveCount 1
                $script:did[0] | Should -BeLike "says: Nothing was removed.*$($script:copies[0])"
                Test-Path $script:copies[0] | Should -BeTrue
            }
            It 'stays when the answer is no, and when Windows cannot move it' {
                $p = Show-Page (New-Page Duplicates)
                $script:answer = 'No'
                Set-ShownTicks $p 0; Invoke-Click $p.RemoveButton
                $script:did | Should -BeNullOrEmpty
                $script:answer = 'Yes'
                Mock Remove-FileToRecycleBin { throw 'you kept it' }
                Invoke-Click $p.RemoveButton
                $script:did | Should -Be @("says: Sent 0 copies to the Recycle Bin.`n`nCouldn't move:`n$($script:copies[0]): you kept it")
                $p.Rows.Count | Should -Be 2
            }
        }
    }

    Context 'restore points' {
        It 'lists them, newest first, makes one when asked, and lists that' {
            Mock Get-RestorePoints { $script:points }
            Mock Get-RestorePointSpace { '1.2 GB of at most 5 GB' }
            Mock New-RestorePointNow { $script:points = @([pscustomobject]@{ Created = [datetime]'2026-12-02'; Type = 'x'; Description = 'two' }) + $script:points; 'Made a restore point.' }
            $script:points = @()
            $p = Show-Page (New-Page RestorePoints)
            $p.Empty.Text | Should -BeLike 'No restore points.*'
            Close-Page
            $script:points = @([pscustomobject]@{ Created = [datetime]'2026-12-01 03:04'; Type = 'App installed'; Description = 'one' })
            $p = Show-Page (New-Page RestorePoints)
            $p.Rows[0].Cells | Should -Be @('1 December 2026, 03:04', 'App installed', 'one')
            $p.Summary.Text | Should -Be '1 restore point; the newest is from Tuesday 1 December 2026, 03:04.'
            $p.Note.Text | Should -BeLike "*They use 1.2 GB of at most 5 GB on $env:SystemDrive (*"
            Invoke-Click $p.Create
            Get-Shown $p 2 | Should -Be 'two,one'
            $p.Sort(0, $false); Get-Shown $p 2 | Should -Be 'one,two'
            Invoke-Click $p.OpenButton
            $script:did | Should -Be @('says: Made a restore point.', 'starts: rstrui.exe ')
        }
        It 'says when they cannot be read' {
            Mock Get-RestorePoints { throw 'Access denied' }
            (Show-Page (New-Page RestorePoints)).Empty.Text | Should -Be "Couldn't read the restore points: Access denied"
        }
    }

    # What can't be simply undone: Enter gives the safe answer, and the first button says what it does.
    It 'asks before <Kind> with <Yes> and the safe answer on Enter' -ForEach @(
        @{ Kind = 'UnusedApps'; Yes = 'Uninstall'; Safe = 'Cancel'; At = 0; Button = 'Uninstall' }
        @{ Kind = 'UnusedApps'; Yes = 'Uninstall'; No = 'Skip this one'; Safe = 'Cancel'; At = 0, 1; Button = 'Uninstall' }
        @{ Kind = 'Undo'; Yes = 'Go back'; Safe = 'Cancel'; Button = 'Go' }
        @{ Kind = 'OldDrivers'; Yes = 'Remove'; Safe = 'Cancel'; At = 0; Button = 'RemoveButton' }
        @{ Kind = 'Duplicates'; Yes = 'To the Recycle Bin'; Safe = 'Cancel'; At = 0; Button = 'RemoveButton' }
    ) {
        Save-UnusedAppsState $LogRoot @{ Run = '2025-12-04 03:00'; Days = 90; Since = '2025-01-14'; Apps = @('A', 'B' | ForEach-Object { [pscustomobject]@{ Name = $_; Bytes = 1; LastUsed = ''; Uninstall = 'x.exe'; Key = '' } }) }
        Mock Get-CurrentUninstall { @{ Text = 'x.exe' } }
        Mock Get-AppListRuns { [pscustomobject]@{ Run = 'r'; Before = 'b'; After = 'a' } }
        Mock Get-RunAppChanges { [pscustomobject]@{ List = 'npm'; Name = 'aa'; Before = '1'; After = '2' } }
        Mock Get-OldDrivers { [pscustomobject]@{ Published = 'oem1.inf'; Name = 'n'; Version = '1'; Date = $null; Class = 'x'; Provider = 'x'; Bytes = 1 } }
        Mock Select-GroupsWithoutCopy { }
        Save-StepState 'duplicate-files' ([pscustomobject]@{ Run = '2025-12-04T12:45:00'; Groups = @([pscustomobject]@{ Bytes = 1; Count = 2; Wasted = 1; Paths = @('D:\a', 'D:\b') }) })
        $p = Show-Page (New-Page $Kind @{ Name = 'aa' })
        if ($null -ne $At) { Set-ShownTicks $p $At }
        $Message::Answer = $null
        $p.$Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        $ask = @([UpdateWindowsApp.Ui]::Open)[-1]
        try {
            $ask | Should -Not -Be $script:window.Window
            $buttons = $ask.Content.FindName('Bar').Children
            @($buttons | ForEach-Object Content) | Should -Be @(@($Yes, $No, $Safe) | Where-Object { $_ })
            @($buttons | Where-Object IsDefault | ForEach-Object Content) | Should -Be @($Safe)
        } finally { $ask.Close(); Wait-Page }
        $script:did | Should -BeNullOrEmpty
    }
}
