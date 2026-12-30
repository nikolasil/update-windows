# The list and tool windows as pages of the main window: the way back, leaving with changes, and leaving while
# something is being looked for (lib\MenuWindows.ps1, lib\RunWindow.ps1, lib\Menu.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Initialize-Ui
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    # Opens a page ($Show) in $main and runs $Steps one after the other, each a moment after the one before.
    function Open-Page([scriptblock]$Show, [scriptblock[]]$Steps) {
        $script:steps = New-Object Collections.Queue
        foreach ($s in $Steps) { $script:steps.Enqueue($s) }
        $script:failed = $null
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [timespan]::FromMilliseconds(150)
        $timer.add_Tick({
            if (-not $main.View -or $main.View.Fill) { return }   # not there yet, or not filled in
            try {
                if ($script:steps.Count) { & $script:steps.Dequeue() $main.View } else { Exit-Page }
            } catch { $script:failed = $_; Exit-Page }
        })
        $timer.Start()
        try { & $Show } finally { $timer.Stop() }
        if ($script:failed) { throw $script:failed }
    }
    # Whatever happens, no test waits for a page.
    function Exit-Page { for ($i = 0; $i -lt 5 -and ($v = $main.View); $i++) { $v.Ended = $true; $v.Rows = @(); $v.Stays = $false; $v.Window.Close() } }
}
AfterAll { Remove-TestFolder }

Describe 'Pages with lists and tools' {
    BeforeEach {
        Mock Write-WindowError { }
        Mock Update-MenuForm { }
        $main = New-MenuForm $RepoRoot
        $main.Window.WindowStartupLocation = 'Manual'; $main.Window.Left = -4000; $main.Window.ShowInTaskbar = $false; $main.Window.ShowActivated = $false
        $main.Window.Show()
        $script:UiOpen.Add($main.Window)   # as Show-UiWindow does: what opens belongs to it
        Set-MenuPage $main 'Clean up'
        $apps = [pscustomobject]@{ Name = 'One'; Where = 'Startup folder (you)'; Command = 'one.exe'; Enabled = $true }, [pscustomobject]@{ Name = 'Two'; Where = 'Startup folder (you)'; Command = 'two.exe'; Enabled = $true }
        Mock Get-StartupApps { $apps }
        Mock Show-MenuMessage { }
    }
    AfterEach { [void]$script:UiOpen.Remove($main.Window); $main.Leaving = $true; $main.Window.Close() }

    It 'has a way back that says where it goes' {
        Open-Page { Show-UiWindow (New-UiListWindow -Title 'Step things' -Columns @(@{ Title = 'Thing'; Width = '*' })) $main } @(
            {
                $main.ViewBackText.Text | Should -Be 'Clean up'
                [Windows.Automation.AutomationProperties]::GetName($main.ViewBack) | Should -Be 'Back to Clean up'
                $script:over = New-UiListWindow -Title 'More' -Columns @(@{ Title = 'Thing'; Width = '*' })
                [void]$main.Window.Dispatcher.BeginInvoke([Action]{ Show-UiWindow $script:over $main })
            }
            { $main.ViewBackText.Text | Should -Be 'Step things'; Invoke-Click $main.ViewBack }
            { $main.ViewBackText.Text | Should -Be 'Clean up'; Invoke-Click $main.ViewBack }
        )
        "$($main.ViewPlace.Visibility)" | Should -Be 'Collapsed'
    }
    It 'goes back on Alt+Left and the back key, not on Left alone' {
        Test-UiBackKey 'System' 'Left' | Should -BeTrue
        Test-UiBackKey 'BrowserBack' 'None' | Should -BeTrue
        Test-UiBackKey 'Left' 'None' | Should -BeFalse
        Test-UiBackKey 'System' 'F4' | Should -BeFalse
    }
    It 'has no bar at the bottom when Close was all there was in it' {
        foreach ($more in $true, $false) {
            $ui = New-UiListWindow -Title 'Things' -Columns @(@{ Title = 'Thing'; Width = '*' })
            if ($more) { [void](Add-UiBarButton $ui 'Do it') }
            Open-Page { Show-UiWindow $ui $main } @({ $script:bar = "$($ui.Bar.Parent.Parent.Visibility)" })
            $script:bar | Should -Be $(if ($more) { 'Visible' } else { 'Collapsed' })
        }
    }
    It 'compares two runs on a page' {
        Mock Get-RunHistory { '2026-12-01 03:00', '2026-12-02 03:00' | ForEach-Object { [pscustomobject]@{ Run = $_; Step = 'x' } } }
        Open-Page { Show-CompareRuns } @({ param($View) $script:page = $View.CompareButton.IsVisible })
        $script:page | Should -BeTrue
    }
    It 'asks once about switches that are not applied yet: <Answer>' -ForEach @(
        @{ Answer = 'Cancel'; Applied = 0; Left = $false }
        @{ Answer = 'No'; Applied = 0; Left = $true }
        @{ Answer = 'Yes'; Applied = 1; Left = $true }
    ) {
        $script:answer = $Answer
        Mock Show-MenuQuestion { $script:answer }
        Mock Set-StartupAppEnabled { $App.Enabled = $Enabled }
        Open-Page { Show-StartupApps } @(
            {
                param($View)
                $View.Rows.Count | Should -Be 2
                $View.Rows[0].Ticked = $false
                # As a click does: picked first, then clicked.
                $main.Nav['Reports'].IsChecked = $true
                Invoke-Click $main.Nav['Reports']
                $script:left = -not $main.View; $script:page = $main.Page
            }
        )
        $script:left | Should -Be $Left
        $script:page | Should -Be $(if ($Left) { 'Reports' } else { 'Clean up' })
        Should -Invoke Show-MenuQuestion -Times 1 -Exactly
        Should -Invoke Set-StartupAppEnabled -Times $Applied -Exactly
    }
    It 'asks nothing when nothing was switched' {
        Mock Show-MenuQuestion { 'Cancel' }
        Open-Page { Show-StartupApps } @({ Invoke-Click $main.ViewBack })
        Should -Invoke Show-MenuQuestion -Times 0 -Exactly
    }
    It 'leaves a search at once, keeps the rest of the window usable meanwhile, and does nothing with half an answer' {
        $script:after = $false
        $ui = New-UiListWindow -Title 'Looking' -Columns @(@{ Title = 'Thing'; Width = '*' })
        # One that doesn't stop when it's asked to.
        Set-Content "$TestTemp\slow.ps1" 'param($Stop) [Threading.Thread]::Sleep(15000)'
        Set-UiFill $ui { Invoke-UiJob $ui "$TestTemp\slow.ps1" @{}; $script:after = $true } 'Test'
        $clock = [Diagnostics.Stopwatch]::StartNew()
        Open-Page { Show-UiWindow $ui $main } @(
            {
                $script:busy = -not $ui.Place.Child.IsEnabled; $script:nav = $main.Nav['Reports'].IsEnabled -and $main.ViewBack.IsEnabled
                Set-MenuPage $main 'Reports'
            }
        )
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 8
        $script:busy | Should -BeTrue
        $script:nav | Should -BeTrue
        $script:after | Should -BeFalse
        $main.Page | Should -Be 'Reports'
        Should -Invoke Write-WindowError -Times 0 -Exactly
    }
    It 'opens the next entry only once the one before has ended' {
        $script:order = @()
        Mock Invoke-MenuEntry {
            $script:order += "$Key starts"
            if ($Key -eq 'one') { $page = New-UiListWindow -Title 'One' -Columns @(@{ Title = 'Thing'; Width = '*' }); Show-UiWindow $page $main; Update-UiNow }
            $script:order += "$Key ends"
        }
        Open-Page { Invoke-MenuKey $main 'one' } @({ Invoke-MenuKey $main 'two' })
        for ($i = 0; $i -lt 20 -and $script:order.Count -lt 4; $i++) { [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
        $script:order -join ', ' | Should -Be 'one starts, one ends, two starts, two ends'
    }
    It 'ends a command that only looks when its page is left, and asks before leaving another: <OnlyLooks>' -ForEach @(@{ OnlyLooks = $true }, @{ OnlyLooks = $false }) {
        Mock Show-MenuQuestion { 'Yes' }
        $script:worker = $null
        Open-Page { $script:well = Show-CommandWindow 'A test' 'cmd /c "waitfor UpdateWindowsTest /t 30"' 'About it.' -OnlyLooks:$OnlyLooks } @(
            { }, { }, { }, { }, { }, { }, { }
            { param($View) $script:worker = $View.Worker; Invoke-Click $main.ViewBack }
        )
        try {
            $script:well | Should -BeFalse
            $script:CommandGoesOn | Should -Be (-not $OnlyLooks)
            $script:worker.HasExited | Should -Be $OnlyLooks
            Should -Invoke Show-MenuQuestion -Times $(if ($OnlyLooks) { 0 } else { 1 }) -Exactly
        } finally { if (-not $script:worker.HasExited) { Stop-ChildProcesses $script:worker.Id; $script:worker.Kill() } }
    }
}

Describe 'Columns of a list' {
    It 'get narrower where there is little room, and leave one sized by hand alone' {
        $ui = New-UiListWindow -Title 'Wide' -Columns @(@{ Title = 'A'; Width = '*' }, @{ Title = 'B'; Width = 300 }, @{ Title = 'C'; Width = 300 })
        $ui.List.Measure((New-Object Windows.Size 736, 300)); $ui.List.Arrange((New-Object Windows.Rect 0, 0, 736, 300))
        Update-UiColumns $ui
        $ui.Columns[1].Column.Width | Should -Be 250
        $ui.Columns[0].Column.Width | Should -Be 200
        $ui.List.Measure((New-Object Windows.Size 1036, 300)); $ui.List.Arrange((New-Object Windows.Rect 0, 0, 1036, 300))
        Update-UiColumns $ui
        $ui.Columns[1].Column.Width | Should -Be 300
        $ui.Columns[1].Column.Width = 400
        Update-UiColumns $ui
        $ui.Columns[1].Column.Width | Should -Be 400
        $ui.Columns[0].Column.Width | Should -Be 300
        $ui.Window.Close()
    }
}
