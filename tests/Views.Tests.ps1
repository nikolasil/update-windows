# The main window with what opens as a page in it (Show-UiView in lib\Ui.ps1, Invoke-MenuKey in lib\Menu.ps1): shown for
# real, off the screen and without taking the keyboard.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Initialize-Ui
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    # As a mouse does: a RadioButton gets picked, too.
    function Invoke-RealClick($Button) { [void][Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Button, @()) }
    # A key on $Control (or the main window); true when something used it.
    function Send-Key([string]$Key, $Control = $main.Window) {
        foreach ($on in 'PreviewKeyDown', 'KeyDown') {
            $e = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), ([Windows.PresentationSource]::FromVisual($main.Window)), 0, ([Windows.Input.Key]$Key)
            $e.RoutedEvent = [Windows.Input.Keyboard]::"${on}Event"
            $Control.RaiseEvent($e)
            if ($e.Handled) { return $true }
        }
        $false
    }
    function Get-Focus { [Windows.Input.FocusManager]::GetFocusedElement($main.Window) }
    # What a click does: not inside the timer of the steps, which would stand still while a page is open.
    function Start-Later([scriptblock]$Do) {
        $go = ${function:Invoke-UiHandler}
        [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{ & $go $null $null $Do 'Test' }.GetNewClosure())
    }
    function Open-Key([string]$Key) { $script:key = $Key; Start-Later { Invoke-MenuKey $main $script:key } }
    function Get-Asked { @($script:UiOpen | Where-Object { $_.IsVisible -and $_.Tag.IsMessage })[-1].Tag }
    # A window as the menu's entries open them. $script:page is the last one made.
    function Show-TestPage([string]$Name) {
        $ui = New-UiWindow -Title $Name -Xaml '<StackPanel><TextBox x:Name="Box"/><ComboBox x:Name="Combo"><ComboBoxItem Content="a"/></ComboBox><Button x:Name="Go" Content="Go" IsDefault="True"/><Button x:Name="Cancel" Content="Cancel" IsCancel="True"/></StackPanel>'
        foreach ($n in 'Box', 'Combo', 'Go', 'Cancel') { $ui[$n] = $ui.Window.FindName($n) }
        $ui.Name = $Name; $ui.Opened = 0; $ui.Keys = @()
        Add-UiHandler $ui.Window 'ContentRendered' { param($Source) $Source.Tag.Opened++ } 'Test'
        Add-UiHandler $ui.Window 'PreviewKeyDown' { param($Source, $E) $Source.Tag.Keys += "$($E.Key)" } 'Test'
        Add-UiHandler $ui.Window 'SizeChanged' { param($Source) if ($null -eq $Source.Tag.Clickable) { $Source.Tag.Clickable = $Source.Tag.Place.IsHitTestVisible } } 'Test'
        if ($script:asks) { Add-UiHandler $ui.Window 'Closing' { param($Source, $E) $script:questions++; $E.Cancel = "$(Show-Message @($Source.Tag, 'Save?', 'x', 'YesNo'))" -ne 'Yes' } 'Test' }
        $script:page = $ui; $script:pages += $ui
        [void](Show-UiWindow $ui)
        $script:ended += $Name
        if ($script:after) { & $script:after }
    }
    # After a step went wrong: out of everything that's open, so that the test ends (or else the whole file, at once).
    function Stop-Steps {
        if (++$script:rounds -gt 150) { [Console]::Error.WriteLine("The windows didn't close. $script:stuck"); [Environment]::Exit(1) }
        $script:asks = $false; $script:after = $null; $script:jobEnds = $true; $main.Next = $null; $main.View = $null
        foreach ($p in $script:pages) { if ($p.Frame) { $p.Frame.Continue = $false } }
        $open = $script:UiOpen.ToArray()
        try { $open[-1].Close() } catch { }   # the one on top; the next one comes the next time
    }
    # Shows the main window and does $Steps one after another; one that gives 'wait' is tried again, for 5 seconds at most.
    # The last one is followed by closing the main window.
    function Invoke-Steps([scriptblock[]]$Steps) {
        $script:steps = $Steps; $script:at = 0; $script:pages = @(); $script:rounds = 0; $script:tries = 0; $script:stuck = $null
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [timespan]::FromMilliseconds(20)
        $timer.add_Tick({
            param($Source)
            if (-not $main.Window.IsVisible) { return }
            if ($script:stuck) { Stop-Steps; return }
            try {
                if ($script:at -ge $script:steps.Count) { $Source.Stop(); $script:page = $null; $main.Window.Close(); return }
                if ("$(& $script:steps[$script:at])" -eq 'wait') {
                    if (++$script:tries -lt 250) { return }
                    throw 'waited for nothing'
                }
                $script:at++; $script:tries = 0
            } catch {
                $script:stuck = "step $($script:at + 1): $_ $($_.InvocationInfo.PositionMessage)"
            }
        })
        $timer.Start()
        try { [void](Show-UiWindow $main) } finally { $timer.Stop() }
        $script:stuck | Should -BeNullOrEmpty
    }
    # Asks as the app does, but doesn't come to the front of what the person at this PC does.
    $script:newMessage = ${function:New-MessageWindow}
    function New-MessageWindow { $m = & $script:newMessage @args; $m.Window.ShowActivated = $false; $m.Window.ShowInTaskbar = $false; $m }
}
AfterAll { Remove-TestFolder }

Describe 'Pages in the main window' {
    BeforeEach {
        Mock Get-UpdateTask { }
        Mock Get-UpdateTaskStatus { 'Not scheduled.' }
        Mock Test-Shortcut { $false }
        Mock Test-RunInProgress { $false }
        Mock Start-CleanupSizes { @{ Fake = $true } }
        Mock Receive-CleanupSizes { $null }
        Mock Get-DiskSpace { @{ Drive = $env:SystemDrive; Label = 'Windows'; FreeGB = 100; SizeGB = 400 } }
        Mock Get-DriverBackupsText { '' }
        Mock Start-App { throw 'nothing may be started' }
        Mock Start-Process { throw 'nothing may be started' }
        $script:errors = @()
        Mock Write-WindowError { $script:errors += "$Where`: $ErrorRecord $($ErrorRecord.InvocationInfo.PositionMessage)" }
        Mock Invoke-MenuItem { $script:started += $Item.Key; if ($Item.Key -in 'settings', 'logs', 'reports', 'unused') { Show-TestPage $Item.Key } }
        $script:started = @(); $script:ended = @(); $script:asks = $false; $script:questions = 0; $script:after = $null; $script:page = $null
        $main = New-MenuForm $RepoRoot
        $w = $main.Window
        $w.WindowStartupLocation = 'Manual'; $w.Left = -4000; $w.Top = 0; $w.ShowActivated = $false; $w.ShowInTaskbar = $false
        # The pages are made when they're needed, and the window goes without "Closing...": both only take time here.
        $main.Maker.Interval = [timespan]::FromHours(1)
        Mock Show-UiFarewell { $Ui.Leaving = $true; $true }
        Update-MenuForm $main
    }
    AfterEach { try { $main.Window.Close() } catch { }; $script:errors | Should -BeNullOrEmpty }

    It 'opens one in there, and goes back to the card that was clicked' {
        Invoke-Steps @(
            { Set-MenuPage $main 'Clean up'; [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $main.Buttons['unused']); Start-Later { Invoke-Click $main.Buttons['unused'] } }
            { if (-not $page.Opened) { 'wait' } }
            {
                $main.View | Should -Be $page
                $main.ViewBackText.Text | Should -Be 'Clean up'
                "$($main.Scroll.Visibility)" | Should -Be 'Collapsed'
                Get-Focus | Should -Be $page.Box
                $script:UiOpen.Count | Should -Be 1
                Update-MenuForm $main   # as every 5 seconds
                Get-Focus | Should -Be $page.Box
                Invoke-Click $main.ViewBack
            }
            { if (-not $script:ended) { 'wait' } }
            {
                $main.View | Should -BeNullOrEmpty
                "$($main.Scroll.Visibility)" | Should -Be 'Visible'
                Get-Focus | Should -Be $main.Buttons['unused']
            })
        $main.Window.IsVisible | Should -BeFalse
    }
    It 'takes no clicks for a moment, so a double click on its card does nothing in there' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $page.Clickable | Should -BeFalse }   # when it got its place
            { if (-not $page.Place.IsHitTestVisible) { 'wait' } })
    }
    It 'goes back to the same button when the card was made anew meanwhile or is off' {
        Invoke-Steps @(
            { Set-MenuPage $main 'Clean up'; [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $main.Nav['Home']); Open-Key 'unused' }
            { if (-not $page.Opened) { 'wait' } }
            { $page.Focus = New-Object Windows.Controls.Button; $page.Window.Close(); Get-Focus | Should -Be $main.Buttons['unused'] })
    }
    It 'gives way to another entry once its code has ended, without piling up' {
        $script:sizes = @()
        Invoke-Steps @(
            { $script:n = 0; Open-Key 'logs' }
            {
                if (-not $page.Opened) { return 'wait' }
                $script:sizes += (New-Object Diagnostics.StackTrace).FrameCount
                if (++$script:n -ge 8) { return }
                Start-Later { Invoke-MenuKey $main $(if ($script:n % 2) { 'reports' } else { 'logs' }) }
                $script:page = $null
                'wait'; $script:tries = 0
            })
        $script:started.Count | Should -Be 8
        $script:ended.Count | Should -Be 8
        # (.NET leaves some calls out once they ran often: it gets a little less deep.)
        $script:sizes[-1] | Should -BeLessThan ($script:sizes[0] + 20) -Because "the stack was $($script:sizes -join ', ') deep"
    }
    It 'waits with the next one for a question that the last one asks after closing' {
        Invoke-Steps @(
            { $script:after = { $script:after = $null; $script:answer = "$(Show-Message @('Apply it now?', 'x', 'YesNo'))"; $script:ended += 'asked' }; Open-Key 'settings' }
            { if (-not $page.Opened) { 'wait' } }
            { Open-Key 'logs' }
            { if (-not (Get-Asked)) { 'wait' } }
            { $script:tries++; if ($script:tries -lt 10) { 'wait' } }
            { $main.View | Should -BeNullOrEmpty; $script:started | Should -Be @('settings'); Invoke-Click (Get-Asked).Buttons['Yes'] }
            { if ($main.View.Name -ne 'logs') { 'wait' } }
            { $script:ended | Should -Be @('settings', 'asked'); $script:answer | Should -Be 'Yes' })
    }
    It 'waits for work that stops when its page is closed' {
        Invoke-Steps @(
            { $script:after = $null; Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $script:job = $page; $script:jobEnds = $false; Start-Later { $p = $script:job; Set-UiBusy $p $true; while (-not $script:jobEnds) { Update-UiNow; Start-Sleep -Milliseconds 5 }; Set-UiBusy $p $false; $script:ended += 'work' } }
            { if ($main.Window.Content.IsEnabled) { 'wait' } }
            { Open-Key 'reports' }
            { if (-not $script:job.Gone) { 'wait' } }
            { $script:tries++; if ($script:tries -lt 10) { 'wait' } }
            { $script:started | Should -Be @('logs'); $script:jobEnds = $true }
            { if ($main.View.Name -ne 'reports' -or -not $page.Opened) { 'wait' } }
            { $script:ended | Should -Be @('work', 'logs'); $main.Window.Content.IsEnabled | Should -BeTrue })
    }
    It 'stays when it says so: another page, the search, another entry or closing the window' {
        Invoke-Steps @(
            { $script:asks = $true; Set-MenuPage $main 'Clean up'; Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { Start-Later { Invoke-RealClick $main.Nav['Reports'] } }
            { if (-not (Get-Asked)) { 'wait' } }
            { Invoke-MenuKey $main 'reports'; Close-UiViews $main | Should -BeFalse; Invoke-Click (Get-Asked).Buttons['No'] }
            { if (Get-Asked) { 'wait' } }
            { $script:questions | Should -Be 1; $main.Nav['Clean up'].IsChecked | Should -BeTrue; $main.Page | Should -Be 'Clean up'; Start-Later { $main.Search.Text = 'x' } }
            { if (-not (Get-Asked)) { 'wait' } }
            { Invoke-Click (Get-Asked).Buttons['No'] }
            { if (Get-Asked) { 'wait' } }
            { $script:questions | Should -Be 2; $main.Search.Text | Should -Be ''; Open-Key 'reports' }
            { if (-not (Get-Asked)) { 'wait' } }
            { Invoke-Click (Get-Asked).Buttons['No'] }
            { if (Get-Asked) { 'wait' } }
            { $script:questions | Should -Be 3; Start-Later { $main.Window.Close() } }
            { if (-not (Get-Asked)) { 'wait' } }
            { Invoke-Click (Get-Asked).Buttons['No'] }
            { if (Get-Asked) { 'wait' } }
            {
                $script:questions | Should -Be 4
                $main.Leaving | Should -Not -BeTrue
                $main.View | Should -Be $page
                "$($main.ViewPlace.Visibility)" | Should -Be 'Visible'
                $script:started | Should -Be @('logs')
                $script:asks = $false
                Start-Later { Invoke-RealClick $main.Nav['Reports'] }
            }
            { if (-not (Get-Asked)) { 'wait' } }
            { Invoke-Click (Get-Asked).Buttons['Yes'] }
            { if ($main.Page -ne 'Reports') { 'wait' } }
            { $script:questions | Should -Be 5; $main.View | Should -BeNullOrEmpty })
    }
    It 'does nothing else while a question is open' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $script:p = $page; Start-Later { $script:answer = "$(Show-Message @($script:p, 'Sure?', 'x', 'YesNo'))" } }
            { if (-not (Get-Asked)) { 'wait' } }
            {
                (Get-Asked).Window.Owner | Should -Be $main.Window
                Invoke-MenuKey $main 'reports'
                Set-MenuPage $main 'Update'
                $main.View | Should -Be $script:p
                $main.Page | Should -Be 'Home'
                Invoke-Click (Get-Asked).Buttons['Yes']
            }
            { if (-not $script:answer) { 'wait' } }
            { $script:answer | Should -Be 'Yes'; $script:started | Should -Be @('logs') })
    }
    It 'closes with the window, one on top of another too, and nothing goes on afterwards' {
        Mock Show-Message { }
        $script:after = { if ($script:ended.Count -lt 2) { $script:visible = $main.Window.IsVisible } }
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $script:under = $page; Start-Later { Show-TestPage 'top' } }
            { if ($page.Name -ne 'top' -or -not $page.Opened) { 'wait' } }
            { $main.ViewBackText.Text | Should -Not -Be $main.Page; $page.Key | Should -BeNullOrEmpty; $script:under.Place.IsVisible | Should -BeFalse })
        $script:ended | Should -Be @('top', 'logs')
        $main.View | Should -BeNullOrEmpty
        $script:UiOpen.Count | Should -Be 0
        Invoke-MenuKey $main 'reports'   # too late
        $script:started | Should -Be @('logs')
        Should -Invoke Show-Message -Times 0 -Exactly
    }
    It 'leaves the ones on top alone when one below is closed' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $script:under = $page; Start-Later { Show-TestPage 'top' } }
            { if ($page.Name -ne 'top' -or -not $page.Opened) { 'wait' } }
            { $script:under.Window.Close(); $main.View | Should -Be $page; $page.Window.Close(); $main.View | Should -BeNullOrEmpty; $main.ViewArea.Children.Count | Should -Be 0 }
            { if ($script:ended.Count -lt 2) { 'wait' } })
    }
    It 'goes back on Esc, but first closes an open list; its keys come before the window''s' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $page.Combo.IsDropDownOpen = $true; Send-Key 'Escape' $page.Combo | Should -BeTrue; $page.Combo.IsDropDownOpen | Should -BeFalse; $main.View | Should -Be $page }
            { Send-Key 'F5' $page.Box | Should -BeFalse; $page.Keys | Should -Be @('Escape', 'F5'); $script:p = $page; Send-Key 'Escape' $page.Box | Should -BeTrue; $script:p.Gone | Should -BeTrue; $main.Window.IsVisible | Should -BeTrue })
    }
    It 'does not press the button that Enter is for in there from the search or the left' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            {
                # (True: used, so the button doesn't get it.)
                foreach ($c in @(@($main.Search, $true), @($main.Nav['Home'], $true), @($page.Box, $false))) {
                    [void][Windows.Input.Keyboard]::Focus($c[0])
                    $c[0].IsKeyboardFocused | Should -BeTrue
                    Send-Key 'Return' $c[0] | Should -Be $c[1]
                }
            })
    }
    It 'closes only itself with a button that has IsCancel' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { $script:p = $page; Invoke-RealClick $page.Cancel; $script:p.Gone | Should -BeTrue; $main.Window.IsVisible | Should -BeTrue; $main.Leaving | Should -Not -BeTrue })
    }
    It 'keeps the keyboard in the search while the page goes' {
        Invoke-Steps @(
            { Set-MenuPage $main 'Clean up'; [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $main.Buttons['unused']); Open-Key 'unused' }
            { if (-not $page.Opened) { 'wait' } }
            {
                [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $main.Search)
                $main.Search.Text = 'l'
                $main.View | Should -BeNullOrEmpty
                Get-Focus | Should -Be $main.Search
                "$($main.Found.Visibility)" | Should -Be 'Visible'
            })
    }
    It 'finds its own $ui from what is in it, also after it is closed, and the window''s from the rest' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            {
                $page.Combo.IsDropDownOpen = $true
                foreach ($c in $page.Box, $page.Go, $page.Combo, $page.Combo.Items[0]) { Get-UiRoot $c | Should -Be $page }
                $page.Combo.IsDropDownOpen = $false
                foreach ($c in $main.Nav['Home'], $main.Search, $main.ViewBack, $main.HomeActions.Children[0]) { Get-UiRoot $c | Should -Be $main }
                Get-UiRoot (New-Object Windows.Controls.Button) | Should -BeNullOrEmpty
                Get-UiTop $page | Should -Be $main
                Test-UiShown $page | Should -BeTrue
                $script:p = $page; $page.Window.Close()
                Get-UiRoot $script:p.Box | Should -Be $script:p
                Test-UiShown $script:p | Should -BeFalse
            })
    }
    It 'finds it from inside a table and its headers' {
        Mock Invoke-MenuItem {
            $ui = New-UiListWindow -Title 'Things' -TickBoxes -Columns @(@{ Title = 'Thing'; Width = '*' })
            Set-UiRows $ui @(New-UiRow @('one') -Group 'g')
            $script:page = $ui
            Add-UiHandler $ui.Window 'ContentRendered' { param($Source) $Source.Tag.Opened = 1 } 'Test'
            [void](Show-UiWindow $ui)
        }
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            {
                "$($page.CloseButton.Visibility)" | Should -Be 'Collapsed'
                $found = New-Object Collections.Queue; $found.Enqueue($page.List); $boxes = @()
                while ($found.Count) { $c = $found.Dequeue(); if ($c -is [Windows.Controls.CheckBox] -or $c -is [Windows.Controls.TextBlock]) { $boxes += $c }; for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($c); $i++) { $found.Enqueue([Windows.Media.VisualTreeHelper]::GetChild($c, $i)) } }
                $boxes.Count | Should -BeGreaterThan 3
                foreach ($b in $boxes) { Get-UiRoot $b | Should -Be $page }
                $tick = @($boxes | Where-Object { $_ -is [Windows.Controls.CheckBox] -and $_ -ne $page.AllBox })[0]
                Invoke-RealClick $tick
                $page.Count.Text | Should -Be '1 item ticked'
            })
    }
    It 'turns dark and narrow with the window' {
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            {
                Update-UiTheme $main -Dark:$false; $light = "$($page.Box.Foreground)"
                Update-UiTheme $main -Dark; "$($page.Box.Foreground)" | Should -Not -Be $light
                $main.Window.Width = 870
            }
            { if (-not $main.Compact) { 'wait' } }
            { $main.SearchTop.Children.Contains($main.SearchBox) | Should -BeTrue; "$($main.ViewPlace.Visibility)" | Should -Be 'Visible'; "$($main.Scroll.Visibility)" | Should -Be 'Collapsed'; $main.View | Should -Be $page })
    }
    It 'takes a switch that a refresh sets for no click, with a page open or while the window closes' {
        $script:task = $null
        Mock Get-UpdateTask { $script:task }
        Invoke-Steps @(
            { Open-Key 'logs' }
            { if (-not $page.Opened) { 'wait' } }
            { Initialize-MenuPage $main 'This tool'; $script:task = @{ Fake = 1 }; $main.Cache.Stamp = $null; Update-MenuForm $main; $main.Buttons['schedule'].IsChecked | Should -BeTrue; $main.View | Should -Be $page }
            { $content = $main.Window.Content; $main.Window.Content = $null; $main.Buttons['schedule'].IsChecked = $false; $main.Window.Content = $content })
        $script:started | Should -Be @('logs')
    }
    It 'leaves nothing behind after many' {
        $script:gone = New-Object Collections.ArrayList
        $script:after = { [void]$script:gone.Add((New-Object WeakReference $script:page.Place)); $script:page = $null; $script:pages = @() }
        $handlers = $main.On.Count
        Invoke-Steps @(
            { $script:n = 0; Open-Key 'logs' }
            {
                if (-not $page.Opened) { return 'wait' }
                $script:tries = 0
                $page.Window.Close()
                if (++$script:n -lt 12) { $page.Opened = 0; Open-Key 'logs'; 'wait' }
            }
            { if ($script:gone.Count -lt 12 -or $main.Opening) { 'wait' } }
            # (.NET lets go of the last ones a little later.)
            { $script:tries += 4; [GC]::Collect(); [GC]::WaitForPendingFinalizers(); if (@($script:gone | Where-Object { $_.IsAlive }).Count -gt 6) { Start-Sleep -Milliseconds 50; 'wait' } }
            {
                $main.On.Count | Should -Be $handlers
                $main.ViewArea.Children.Count | Should -Be 0
            })
    }
}
