# The windows' look and pieces (lib\Ui.ps1): built, not shown.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Initialize-Ui
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
}
AfterAll { Remove-TestFolder }

Describe 'Colours' {
    It 'has the same names in both themes and in high contrast' {
        $light = @($UiPalette.light.Keys | Sort-Object)
        @($UiPalette.dark.Keys | Sort-Object) | Should -Be $light
        @($UiContrast.Keys | Sort-Object) | Should -Be $light
    }
    It 'changes an open window to the other theme' {
        $ui = New-UiWindow -Dark:$false
        $ui.Window.Background.Color.ToString() | Should -Be '#FFF3F3F3'
        Update-UiTheme $ui -Dark
        $ui.Window.Background.Color.ToString() | Should -Be '#FF202020'
        $ui.Window.Close()
    }
}

Describe 'Messages' {
    It 'makes the first line the headline, and names the buttons' {
        $ui = New-MessageWindow "Stop the run?`n`nThe rest is not run." 'Title' 'YesNo' 'Warning' @{ Yes = 'Stop the run' }
        $ui.Head.Text | Should -Be 'Stop the run?'
        $ui.Text.Text | Should -Be 'The rest is not run.'
        $ui.Window.Title | Should -Be 'Title'
        @($ui.Buttons.Values | ForEach-Object Content) | Should -Be @('Stop the run', 'No')
        $ui.Window.Close()
    }
    It 'shows other texts as they are, also with characters XAML has a use for' {
        $ui = New-MessageWindow "Couldn't read <x> & {y}"
        $ui.Text.Text | Should -Be "Couldn't read <x> & {y}"
        "$($ui.Head.Visibility)" | Should -Be 'Collapsed'
        @($ui.Buttons.Keys) | Should -Be @('OK')
        $ui.Window.Close()
    }
    It 'answers <Esc> on Esc and <Enter> on Enter for <Buttons> with <Icon>' -ForEach @(
        @{ Buttons = 'OK'; Icon = 'Warning'; Esc = 'OK'; Enter = 'OK' }
        @{ Buttons = 'YesNo'; Icon = 'Question'; Esc = 'No'; Enter = 'Yes' }
        @{ Buttons = 'YesNo'; Icon = 'Warning'; Esc = 'No'; Enter = 'No' }
        @{ Buttons = 'YesNoCancel'; Icon = 'Question'; Esc = 'Cancel'; Enter = 'Yes' }
        @{ Buttons = 'OKCancel'; Icon = 'Question'; Esc = 'Cancel'; Enter = 'OK' }
    ) {
        $ui = New-MessageWindow 'x' 'x' $Buttons $Icon
        $ui.Result | Should -Be $Esc
        @($ui.Buttons.Values | Where-Object IsCancel)[0].Tag | Should -Be $Esc
        @($ui.Buttons.Values | Where-Object IsDefault)[0].Tag | Should -Be $Enter
        Invoke-Click $ui.Buttons[0]
        $ui.Result | Should -Be @($ui.Buttons.Keys)[0]
    }
    It 'gives back the button pressed, whatever the owner is' {
        $form = New-Object Windows.Forms.Form
        $window = New-UiWindow
        $script:owners = @()
        Mock Show-UiWindow { $script:owners += , $Owner; $Ui.Result = 'Yes' }
        try {
            foreach ($o in $form, $window.Window, $window) { Show-Message @($o, 'Sure?', 'Title', 'YesNo', 'Question') | Should -Be 'Yes' }
            Show-Message @($null, 'Sure?', 'Title', 'YesNo') | Should -Be 'Yes'
            "$(Show-Message @('Sure?', 'Title', 'YesNo'))" | Should -Be 'Yes'
            $script:owners[0] | Should -Be $form
            $script:owners[1] | Should -Be $window.Window
            $script:owners[3] | Should -BeNullOrEmpty
        } finally { $form.Dispose(); $window.Window.Close() }
    }
}

Describe 'List windows' {
    BeforeEach {
        $ui = New-UiListWindow -Title 'Unused apps' -TickBoxes -Noun 'app' -Empty 'None.' -Columns @(@{ Title = 'App'; Width = '*' }, @{ Title = 'Size'; Width = 90; Align = 'Right' })
        $button = Add-UiBarButton $ui 'Uninstall...' -NeedsTicks
        Set-UiRows $ui @((New-UiRow @('B', '9 MB') -Data 'b' -Sort @($null, 9)), (New-UiRow @('A', '10 MB') -Data 'a' -Sort @($null, 10)), (New-UiRow @('C', '1 MB') -Data 'c' -Sort @($null, 1) -NoTick))
    }
    AfterEach { $ui.Window.Close() }
    It 'counts what is ticked, and has its buttons on only then' {
        $ui.Count.Text | Should -Be '0 apps ticked'
        $button.IsEnabled | Should -BeFalse
        $ui.Rows[0].Ticked = $true
        Update-UiCount $ui
        $ui.Count.Text | Should -Be '1 app ticked'
        $button.IsEnabled | Should -BeTrue
        $ui.AllBox.IsChecked | Should -BeNullOrEmpty
        @(Get-UiTicked $ui | ForEach-Object Data) | Should -Be @('b')
        $ui.CountText = { param($Rows) "$($Rows.Count) picked" }
        Update-UiCount $ui
        $ui.Count.Text | Should -Be '1 picked'
    }
    It 'sorts by a column, and the other way when asked again' {
        Set-UiSort $ui 1
        @($ui.List.Items | ForEach-Object Data) | Should -Be @('c', 'b', 'a')
        Set-UiSort $ui 1
        @($ui.List.Items | ForEach-Object Data) | Should -Be @('a', 'b', 'c')
        Set-UiSort $ui 0
        @($ui.List.Items | ForEach-Object Data) | Should -Be @('a', 'b', 'c')
    }
    It 'says when there is nothing' {
        "$($ui.Empty.Visibility)" | Should -Be 'Collapsed'
        Set-UiRows $ui @()
        "$($ui.Empty.Visibility)" | Should -Be 'Visible'
        $ui.Count.Text | Should -Be ''
    }
    It 'puts rows under the headings of their groups' {
        Set-UiRows $ui @((New-UiRow @('1') -Group 'x'), (New-UiRow @('2') -Group 'y'), (New-UiRow @('3') -Group 'x'))
        @($ui.List.Items.Groups | ForEach-Object { "$($_.Name) $($_.ItemCount)" }) | Should -Be @('x 2', 'y 1')
    }
}

Describe 'Pieces' {
    It 'has a number box that stays within its limits' {
        $n = New-UiNumberBox 9 0 10 'minutes'
        Invoke-Click $n.Root.Children[2]; Invoke-Click $n.Root.Children[2]
        $n.Box.Text | Should -Be '10'
        $n.Box.Text = 'x'
        Invoke-Click $n.Root.Children[1]
        $n.Box.Text | Should -Be '0'
    }
    It 'has a button per day' {
        $d = New-UiDays @('Sunday', 'Monday')
        @($d.Buttons.Keys | Where-Object { $d.Buttons[$_].IsChecked }) | Should -Be @('Monday', 'Sunday')
    }
    It 'names what is on a card for screen readers' {
        $card = New-UiCard -Icon 0xE713 -Title 'Scheduled runs' -Help 'By itself' -Switch
        [Windows.Automation.AutomationProperties]::GetName($card.Button) | Should -Be 'Scheduled runs'
    }
    It 'writes an error in a handler to the log instead of ending the program' {
        Mock Write-WindowError { }
        Mock Show-Message { }
        $b = New-UiButton 'x'
        Add-UiHandler $b 'Click' { throw 'oops' } 'Here'
        { Invoke-Click $b } | Should -Not -Throw
        Should -Invoke Write-WindowError -Times 1 -Exactly -ParameterFilter { $Where -eq 'Here' -and "$ErrorRecord" -eq 'oops' }
        Should -Invoke Show-Message -Times 1 -Exactly -ParameterFilter { "$($Parts[1])" -like "*didn't finish: oops*" }
    }
    It 'shows no message for an error nobody clicked for' {
        Mock Write-WindowError { }
        Mock Show-Message { }
        $t = New-Object Windows.Controls.TextBox
        Add-UiHandler $t 'TextChanged' { throw 'oops' } 'Here'
        $t.Text = 'a'
        Should -Invoke Write-WindowError -Times 1 -Exactly
        Should -Invoke Show-Message -Times 0 -Exactly
    }
}

Describe 'Taskbar' {
    It 'shows this app instead of Windows PowerShell' {
        Set-UiTaskbarName
        $name = ''
        [void][UpdateWindows.DarkTheme]::GetCurrentProcessExplicitAppUserModelID([ref]$name)
        $name | Should -Be 'nikolasil.UpdateWindows'
        foreach ($f in 'launcher\Launcher.cs', 'installer\setup.iss') { Get-Content "$RepoRoot\$f" -Raw | Should -BeLike "*`"$name`"*" }
    }
    It 'has the icon in each size, without holding on to its file' {
        $copy = Join-Path $TestTemp 'app.ico'
        Initialize-Ui
        (Get-UiAppIcon).Decoder.Frames.Count | Should -BeGreaterThan 5
        Copy-Item "$RepoRoot\lib\app.ico" $copy
        $frame = [Windows.Media.Imaging.BitmapFrame]::Create([uri]$copy, 'None', 'OnLoad')
        $frame | Should -Not -BeNullOrEmpty
        { Remove-Item $copy -ErrorAction Stop } | Should -Not -Throw
    }
}

Describe 'Closing a window' {
    BeforeEach {
        $ui = New-UiWindow -Title 'T' -Width 700 -Height 500 -Xaml '<Grid/>'
        $ui.Window.WindowStartupLocation = 'Manual'; $ui.Window.Left = -3000; $ui.Window.ShowActivated = $false
        # Closes it when it's on the screen, and looks at it while it goes.
        $script:seen = @(); $script:tries = 0
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [timespan]::FromMilliseconds(100); $timer.Tag = $ui
        $timer.add_Tick({
            param($Source)
            $w = $Source.Tag.Window
            if (-not $w.IsVisible) { return }
            $script:tries++
            $w.Close()
        })
        # One of its own: the first is busy while the window closes.
        $watch = New-Object Windows.Threading.DispatcherTimer
        $watch.Interval = $timer.Interval; $watch.Tag = $ui
        $watch.add_Tick({ param($Source) if ($Source.Tag.Leaving) { $script:seen += "$($Source.Tag.Window.Content.Children[1].Text)" } })
        $watch.Start()
    }
    AfterEach { $timer.Stop(); $watch.Stop() }
    It 'says so with a spinner, and is gone in a moment' -Skip:(-not [bool]((Add-Type -AssemblyName PresentationFramework -PassThru) -and [Windows.SystemParameters]::ClientAreaAnimation)) {
        $timer.Start()
        [void](Show-UiWindow $ui)
        $script:seen | Should -Contain 'Closing...'
        $ui.Window.IsVisible | Should -BeFalse
    }
    It 'stays, without saying so, when it has a reason to' {
        $ui.Window.add_Closing({ $_.Cancel = $script:tries -lt 3 })
        $timer.Start()
        [void](Show-UiWindow $ui)
        $script:tries | Should -Be 3
    }
    It 'cannot be closed twice' {
        $ui.Leaving = $true
        Show-UiFarewell $ui | Should -BeFalse
        $ui.Window.Close()
    }
}

Describe 'A window that is filled once it is drawn' {
    BeforeEach { Mock Write-WindowError { }; $script:fills = 0 }
    It 'shows first, and is filled once' {
        $ui = New-UiListWindow -Title 'Things' -Columns @(@{ Title = 'Thing'; Width = '*' }) -Empty 'Looking...'
        $ui.Window.ShowActivated = $false; $ui.Window.WindowStartupLocation = 'Manual'; $ui.Window.Left = -4000; $ui.Window.ShowInTaskbar = $false
        Set-UiFill $ui { $script:fills++; $script:wasVisible = $ui.Window.IsVisible; Set-UiRows $ui @(New-UiRow @('one')) } 'Test'
        $ui.Rows.Count | Should -Be 0
        $ui.Window.Show()
        for ($i = 0; $i -lt 100 -and -not $ui.Rows.Count; $i++) { Start-Sleep -Milliseconds 20; [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
        Invoke-UiFill $ui
        $ui.Window.Close()
        $script:fills | Should -Be 1
        $script:wasVisible | Should -BeTrue
        $ui.Rows[0].Cells | Should -Be @('one')
        Should -Invoke Write-WindowError -Times 0 -Exactly
    }
    It 'writes down what goes wrong, instead of ending the program' {
        $ui = New-UiWindow -Title 'x'
        Set-UiFill $ui { throw 'no' } 'Test'
        Invoke-UiFill $ui
        Should -Invoke Write-WindowError -Times 1 -Exactly -ParameterFilter { $Where -eq 'Test' }
        $ui.Window.Close()
    }
}

Describe 'Morning summary window' {
    It 'shows each line, and a button for the report when there is one' {
        $report = Join-Path $TestTemp 'r.html'
        Set-Content $report 'x'
        $ui = New-MorningSummaryWindow 'Updates: 1 step(s) failed' @('FAILED  pip: FAILED (x)', 'Warning  Backups', '', 'Updated (2):', '  Git: 1 -> 2', '  Viber: new -> 24.1') $report
        $ui.Head.Text | Should -Be 'Updates: 1 step(s) failed'
        $ui.Lines.Children.Count | Should -Be 5
        $ui.Lead.Text | Should -BeLike 'This is what the scheduled run did.*tries again what failed*'
        $ui.Lines.Children[0].Children[1].Text | Should -Be 'pip: failed (x)'
        $ui.Lines.Children[3].Text | Should -Be "Git: 1 $([char]0x2192) 2"
        $ui.Lines.Children[4].Text | Should -Be 'Viber 24.1 (new)'
        $ui.OpenButton.Tag | Should -Be $report
        $ui.Window.Close()
        $ui = New-MorningSummaryWindow 'T' @('All 3 steps OK.') (Join-Path $TestTemp 'no.html')
        $ui.OpenButton | Should -BeNullOrEmpty
        $ui.Window.Close()
    }
}

Describe 'For the keyboard and screen readers' {
    It 'says whether a row is ticked, and counts ticks made without a click' {
        $ui = New-UiListWindow -Title 'Things' -TickBoxes -Columns @(@{ Title = 'Name'; Width = '*' })
        $a = New-UiRow @('One') 1; $b = New-UiRow @('Two') 2 -NoTick
        Set-UiRows $ui @($a, $b)
        $a.Said | Should -Be 'Not ticked, One'
        $b.Said | Should -Be 'Two'
        $a.Ticked = $true
        $a.Said | Should -Be 'Ticked, One'
        $box = New-Object Windows.Controls.CheckBox   # a row's box says it to the list
        $e = New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ToggleButton]::CheckedEvent, $box)
        $ui.List.RaiseEvent($e)
        Update-UiNow; Update-UiNow
        $ui.Count.Text | Should -Be '1 item ticked'
        $ui.Window.Close()
    }
    It 'gives a message to the button the keyboard starts at' {
        $ui = New-MessageWindow "Stop the run?`n`nIt stops." 'Update Windows' 'YesNo' 'Warning'
        [Windows.Automation.AutomationProperties]::GetHelpText($ui.Default) | Should -BeLike '*It stops.'
        $ui.Window.Close()
    }
}
