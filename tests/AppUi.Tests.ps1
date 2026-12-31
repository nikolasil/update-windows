# What every window of "Update Windows.exe" is made of (launcher\Ui.cs, Page.cs, ListPage.cs, TextPage.cs, Message.cs):
# most of it built and not shown, the rest off the screen and without taking the keyboard.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $Ui = [UpdateWindowsApp.Ui]; $Message = [UpdateWindowsApp.Message]; $Automation = [Windows.Automation.AutomationProperties]
    $Ui::OffScreen = $true
    [UpdateWindowsApp.HostWindow]::Quick = $true
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
    # As a mouse does: IsCancel works, a switch switches.
    function Invoke-RealClick($Button) { [void][Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Button, @()) }
    # Lets the window's handlers run until $Until is true.
    function Wait-Ui([scriptblock]$Until = { $true }, [int]$Seconds = 5) {
        $end = [datetime]::UtcNow.AddSeconds($Seconds)
        do {
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            if (& $Until) { return }
            Start-Sleep -Milliseconds 5
        } while ([datetime]::UtcNow -lt $end)
        throw "Waited for nothing: $Until"
    }
    function Send-Key($Window, [string]$Key, $Control = $Window) {
        foreach ($on in 'PreviewKeyDown', 'KeyDown') {
            $e = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), ([Windows.PresentationSource]::FromVisual($Window)), 0, ([Windows.Input.Key]$Key)
            $e.RoutedEvent = [Windows.Input.Keyboard]::"${on}Event"
            $Control.RaiseEvent($e)
            if ($e.Handled) { return $true }
        }
        $false
    }
    function Get-Errors { $f = Join-Path $LogRoot 'window-errors.log'; if (Test-Path $f) { [IO.File]::ReadAllText($f); Remove-Item $f } else { '' } }
    function New-Row([string[]]$Cells, [hashtable]$With = @{}) { $r = New-Object UpdateWindowsApp.Row (, $Cells); foreach ($k in $With.Keys) { $r.$k = $With[$k] }; $r }
    function New-List([switch]$Switches) {
        $p = New-Object UpdateWindowsApp.ListPage 'Unused apps', 860, 560
        if ($Switches) { $p.Switches = $true } else { $p.TickBoxes = $true }
        $p.Noun = 'app'
        [void]$p.AddColumn('App', 0, 200, $false); [void]$p.AddColumn('Size', 90, 200, $true)
        $p
    }
    function Set-Rows($Page, $Rows) { $Page.SetRows([UpdateWindowsApp.Row[]]@($Rows)) }
    function Get-Shown($Page) { @($Page.List.Items | ForEach-Object Data) }
    # A window with a page of its own (Home, a button) and a place for others over it, as the main window has.
    function New-Main {
        $script:main = New-Object UpdateWindowsApp.HostWindow 'Main', $false, 900, 600
        $all = $Ui::Load('<DockPanel><TextBox x:Name="Search" DockPanel.Dock="Top"/><Button x:Name="Back" DockPanel.Dock="Top" Content="Back"/><Grid><Button x:Name="First" Content="Home"/><Grid x:Name="Area"/></Grid></DockPanel>')
        $main.Window.Content = $all
        foreach ($n in 'Search', 'Back', 'First', 'Area') { Set-Variable -Scope Script -Name $n -Value $all.FindName($n) }
        $main.Pages = New-Object UpdateWindowsApp.PageStack $main, $Area
        $main.Pages.WaitAt = $Back; $main.Pages.Rest = $First
        $script:mainShown = $main.Open($null)
        Wait-Ui { $main.Window.IsVisible }
        [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $First)
    }
    function New-TextPage([string]$Title) { New-Object UpdateWindowsApp.TextPage $Title, '', 800, 500, 200 }
    function Open-Page($Page) { $script:shown = $main.Show($Page); Wait-Ui { $Page.Filled }; [void](Wait-App $Page.Filled) }
    function Get-Focus($Window = $main.Window) { [Windows.Input.FocusManager]::GetFocusedElement($Window) }
    # $Page.Busy with what the work gives. (PowerShell picks the one for work that gives nothing.)
    function Start-Work($Page, $Task) { ($Page.GetType().GetMethods() | Where-Object { $_.Name -eq 'Busy' -and $_.IsGenericMethod -and $_.GetParameters()[0].ParameterType.Name -like 'Task*' })[0].MakeGenericMethod([string]).Invoke($Page, @($Task)) }
    # A page that does what a test says. (Not a class of this file: that would need the program's types before they're built.)
    . ([scriptblock]::Create(@'
        class TestPage : UpdateWindowsApp.TextPage {
            [scriptblock]$Fills; [scriptblock]$Answers; [scriptblock]$Applies; [int]$Changes
            TestPage() : base('Test', '', 800, 500, 200) { }
            [Threading.Tasks.Task] Opened() { if ($this.Fills) { & $this.Fills }; return [Threading.Tasks.Task]::FromResult($true) }
            [Threading.Tasks.Task[bool]] MayClose() {
                if ($this.Answers) { return [TestPage]::Yes((& $this.Answers $this)) }
                $do = $this.Applies
                return $this.ConfirmClose($this.Changes, [Func[Threading.Tasks.Task[bool]]]{ [Threading.Tasks.Task]::FromResult([bool](& $do)) }.GetNewClosure())
            }
            static [Threading.Tasks.Task[bool]] Yes([Threading.Tasks.Task[string]]$Asked) {
                $r = New-Object 'Threading.Tasks.TaskCompletionSource[bool]'
                $Asked.GetAwaiter().OnCompleted([Action]{ $r.SetResult($Asked.Result -eq 'Yes') }.GetNewClosure())
                return $r.Task
            }
        }
'@))
    # The message that's open, by the words on its buttons.
    function Get-Asked { $w = @($Ui::Open)[-1]; if ($w -and $w.Owner) { $w } }
    function Get-Button($Element, [string]$Words) {
        foreach ($c in [Windows.LogicalTreeHelper]::GetChildren($Element)) {
            if ($c -is [Windows.Controls.Button] -and "$($c.Content)" -eq $Words) { return $c }
            if ($c -is [Windows.DependencyObject]) { $b = Get-Button $c $Words; if ($b) { return $b } }
        }
    }
}
AfterAll { $Ui::OffScreen = $false; [UpdateWindowsApp.HostWindow]::Quick = $false; $Message::Answer = $null; Remove-TestFolder }

Describe 'Messages of the program' {
    BeforeAll {
        function New-Message([string]$Text, [string]$Buttons = 'OK', [string]$Icon = 'None', [hashtable]$Labels = @{}) {
            $words = New-Object 'System.Collections.Generic.Dictionary[string,string]'
            foreach ($k in $Labels.Keys) { $words[$k] = $Labels[$k] }
            New-Object UpdateWindowsApp.Message $Text, 'Title', $Buttons, $Icon, $words, $false
        }
    }
    AfterEach { $Message::Answer = $null }
    It 'makes the first line the headline, and names the buttons' {
        $m = New-Message "Stop the run?`n`nThe rest is not run.`n`nReally." 'YesNo' 'Warning' @{ Yes = 'Stop the run' }
        $m.Head.Text | Should -Be 'Stop the run?'
        $m.Text.Text | Should -Be "The rest is not run.`n`nReally."
        $m.Window.Title | Should -Be 'Title'
        @($m.Buttons.Values | ForEach-Object Content) | Should -Be @('Stop the run', 'No')
        $Automation::GetHelpText($m.Default) | Should -BeLike '*The rest is not run*'
        $m.Window.Close()
    }
    It 'shows other texts as they are, also with characters XAML has a use for' {
        $m = New-Message "Couldn't read <x> & {y}"
        $m.Text.Text | Should -Be "Couldn't read <x> & {y}"
        "$($m.Head.Visibility) $($m.Mark.Visibility)" | Should -Be 'Collapsed Collapsed'
        @($m.Buttons.Keys) | Should -Be @('OK')
        $m.Window.Close()
    }
    It 'answers <Esc> on Esc and <Enter> on Enter for <Buttons> with <Icon>' -ForEach @(
        @{ Buttons = 'OK'; Icon = 'Warning'; Esc = 'OK'; Enter = 'OK' }
        @{ Buttons = 'YesNo'; Icon = 'Question'; Esc = 'No'; Enter = 'Yes' }
        @{ Buttons = 'YesNo'; Icon = 'Warning'; Esc = 'No'; Enter = 'No' }
        @{ Buttons = 'YesNoCancel'; Icon = 'Question'; Esc = 'Cancel'; Enter = 'Yes' }
        @{ Buttons = 'OKCancel'; Icon = 'Question'; Esc = 'Cancel'; Enter = 'OK' }
    ) {
        $m = New-Message 'x' $Buttons $Icon
        $m.Result | Should -Be $Esc
        @($m.Buttons.Values | Where-Object IsCancel)[0].Tag | Should -Be $Esc
        @($m.Buttons.Values | Where-Object IsDefault)[0].Tag | Should -Be $Enter
        $first = @($m.Buttons.Keys)[0]
        Invoke-Click $m.Buttons[$first]
        $m.Result | Should -Be $first
    }
    It 'gives back the button pressed, and its owner waits meanwhile' {
        New-Main
        $asked = $Message::Show($main.Window, 'Sure?', 'T', 'YesNo', 'Question', $null)
        Wait-Ui { (Get-Asked).IsVisible }
        (Get-Asked).Owner | Should -Be $main.Window
        $Ui::Asking($main.Window) | Should -BeTrue
        $over = $Message::Show($main.Window, 'And this?', 'T', 'OK', 'None', $null)   # another one goes over the first
        Wait-Ui { @($Ui::Open).Count -eq 3 }
        @($Ui::Open)[2].Owner | Should -Be @($Ui::Open)[1]
        Invoke-RealClick (Get-Button (Get-Asked) 'OK')
        Wait-App $over | Should -Be 'OK'
        Invoke-RealClick (Get-Button (Get-Asked) 'Yes')
        Wait-App $asked | Should -Be 'Yes'
        $Ui::Asking($main.Window) | Should -BeFalse
        $closed = $Message::Show($main.Window, 'x', 'T', 'YesNoCancel', 'None', $null)
        Wait-Ui { (Get-Asked).IsVisible }
        (Get-Asked).Close()
        Wait-App $closed | Should -Be 'Cancel'
        # Enter and Esc press their buttons.
        foreach ($k in @(@("`r", 'Yes'), @([string][char]27, 'No'))) {
            $asked = $Message::Show($main.Window, 'x', 'T', 'YesNo', 'Question', $null)
            Wait-Ui { (Get-Asked).IsVisible }
            [void][Windows.Input.AccessKeyManager]::ProcessKey([Windows.PresentationSource]::FromVisual((Get-Asked)), $k[0], $false)
            Wait-App $asked | Should -Be $k[1]
        }
        $main.Window.Close(); Wait-App $mainShown | Out-Null
        $Ui::Open.Count | Should -Be 0
    }
    It 'can be answered by a test, without a window' {
        $Message::Answer = { param($Text, $Buttons) $script:said = "$Buttons`: $Text"; if ($Text -eq 'a') { 'Yes' } }
        $p = New-List
        Wait-App $p.Ask('a', 'Go', $null, $null, 'Question') | Should -Be 'Yes'
        $said | Should -Be 'YesNo: a'
        Wait-App $p.Ask('b', 'Go', 'Not', 'Stay', 'Question') | Should -Be 'Cancel'
        Wait-App $p.Say('c', 'Information') | Out-Null
        $said | Should -Be 'OK: c'
    }
}

Describe 'A page with a table' {
    BeforeEach {
        $page = New-List
        $button = $page.AddButton('Uninstall...', $false, $true)
        Set-Rows $page (New-Row @('B', '9 MB') @{ Data = 'b'; Sort = @($null, 9) }), (New-Row @('A', '10 MB') @{ Data = 'a'; Sort = @($null, 10.5) }), (New-Row @('C', '1 MB') @{ Data = 'c'; Sort = @($null, 1); NoTick = $true })
    }
    It 'counts what is ticked, and has its buttons on only then' {
        $page.Count.Text | Should -Be '0 apps ticked'
        $button.IsEnabled | Should -BeFalse
        $page.Rows[0].Ticked = $true
        $page.Count.Text | Should -Be '1 app ticked'
        $button.IsEnabled | Should -BeTrue
        $page.AllBox.IsChecked | Should -BeNullOrEmpty
        @($page.Ticked | ForEach-Object Data) | Should -Be @('b')
        $page.CountText = { param($Rows) "$(@($Rows).Count) picked" }
        $page.Update()
        $page.Count.Text | Should -Be '1 picked'
    }
    It 'ticks all that can be, or none' {
        $page.AllBox.IsChecked = $true
        @($page.Ticked | ForEach-Object Data) | Should -Be @('b', 'a')
        $page.AllBox.IsChecked | Should -BeTrue
        Invoke-RealClick $page.AllBox
        $page.Ticked.Count | Should -Be 0
        $page.Rows[0].Ticked = $true
        $page.AllBox.IsChecked | Should -BeNullOrEmpty
        $page.TickHeader = $false
        $page.AllBox | Should -BeNullOrEmpty
        $page.Count.Text | Should -Be ''
    }
    It 'sorts by a column, and the other way when asked again' {
        Get-Shown $page | Should -Be @('b', 'a', 'c')
        $page.List.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent), $page.Columns[1].Header))
        Get-Shown $page | Should -Be @('c', 'b', 'a')
        $page.List.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent), $page.Columns[1].Header))
        Get-Shown $page | Should -Be @('a', 'b', 'c')
        $page.SelectedRow = $page.Rows[0]
        $page.Sort(0, $false)
        Get-Shown $page | Should -Be @('a', 'b', 'c')
        $page.SelectedRow.Data | Should -Be 'b'
        @($page.Rows | ForEach-Object Data) | Should -Be @('b', 'a', 'c')
    }
    It 'says when there is nothing' {
        "$($page.Empty.Visibility)" | Should -Be 'Collapsed'
        $page.SetRows($null)
        "$($page.Empty.Visibility)" | Should -Be 'Visible'
        $page.Count.Text | Should -Be ''
    }
    It 'puts rows under the headings of their groups' {
        Set-Rows $page (New-Row @('1') @{ Group = 'x' }), (New-Row @('2') @{ Group = 'y' }), (New-Row @('3') @{ Group = 'x' })
        @($page.List.Items.Groups | ForEach-Object { "$($_.Name) $($_.ItemCount)" }) | Should -Be @('x 2', 'y 1')
    }
    It 'says whether a row is ticked to a screen reader' {
        $page.Rows[0].Said | Should -Be 'Not ticked, B, 9 MB'
        $page.Rows[2].Said | Should -Be 'C, 1 MB'
        $page.Rows[0].Ticked = $true
        $page.Rows[0].Said | Should -Be 'Ticked, B, 9 MB'
        $s = New-List -Switches
        Set-Rows $s (New-Row @('x') @{ Ticked = $true })
        $s.Rows[0].Said | Should -Be 'On, x'
        $s.Count.Text | Should -Be ''
    }
    It 'has columns, ticks and the keyboard on the screen, and stays quick with 5000 rows' {
        [void]$page.AddColumn('Last used', 300, 200, $false)
        $w = New-Object UpdateWindowsApp.PageWindow $page, $false
        $done = $w.Open($null)
        Wait-Ui { $page.Filled }
        $widths = @($page.Columns | ForEach-Object { $_.View.Width })
        $widths[1] | Should -Be 114   # room before the next one
        $widths[0] | Should -BeGreaterThan 200
        $page.SelectedRow = $page.Rows[0]
        Send-Key $w.Window 'Space' $page.List | Should -BeTrue
        $page.Rows[0].Ticked | Should -BeTrue
        $w.Window.Width = 560
        Wait-Ui { $page.Columns[2].View.Width -lt 300 }
        $page.Columns[2].View.Width | Should -BeGreaterOrEqual 180
        $rows = [UpdateWindowsApp.Row[]]@(1..5000 | ForEach-Object { New-Object UpdateWindowsApp.Row (, [string[]]@("App $_", "$_ MB", 'x')) })
        for ($i = 0; $i -lt 5000; $i++) { $rows[$i].Group = "Group $($i % 1000)" }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $page.SetRows($rows)
        Wait-Ui
        $page.Sort(0, $true)
        $page.TickAll($true)
        Wait-Ui
        $clock.ElapsedMilliseconds | Should -BeLessThan 3000
        $page.Count.Text | Should -Be '5000 apps ticked'
        $page.Close()
        Wait-App $done | Out-Null
        Get-Errors | Should -Be ''
    }
}

Describe 'Pieces of the program''s windows' {
    BeforeEach { $script:said = @(); $Message::Answer = { param($Text) $script:said += $Text } }
    AfterEach { $Message::Answer = $null }
    It 'has a number box that stays within its limits' {
        $n = $Ui::Number(9, 0, 10, 'minutes', 'Wait')
        Invoke-Click $n.Root.Children[2]; Invoke-Click $n.Root.Children[2]
        $n.Box.Text | Should -Be '10'
        $n.Box.Text = 'x'
        $n.Value | Should -BeNullOrEmpty
        Invoke-Click $n.Root.Children[1]
        $n.Value | Should -Be 0
        $n.Box.Text = '99999999999'
        Invoke-Click $n.Root.Children[2]
        $n.Value | Should -Be 10
    }
    It 'has a button per day' {
        @($Ui::Days([string[]]@('Sunday', 'monday')).Selected) | Should -Be @('Monday', 'Sunday')
    }
    It 'names what is on a card for screen readers' {
        $o = New-Object UpdateWindowsApp.CardOptions; $o.Icon = [char]0xE713; $o.Title = 'Scheduled runs'; $o.Help = 'By itself'; $o.Switch = $true
        $card = $Ui::Card($o)
        $Automation::GetName($card.Switch) | Should -Be 'Scheduled runs'
        $Automation::GetHelpText($card.Switch) | Should -Be 'By itself'
        $o = New-Object UpdateWindowsApp.CardOptions; $o.Title = 'Store'; $o.Help = 'h'; $o.ButtonText = 'Repair...'
        $Automation::GetName($Ui::Card($o).Button) | Should -Be 'Repair...: Store'
    }
    It 'names rows that need a look, and has no button for the others' {
        $a = New-Object UpdateWindowsApp.CardRow; $a.Title = 'No backups'; $a.Tone = 'Warning'; $a.Tag = 1
        $b = New-Object UpdateWindowsApp.CardRow; $b.Title = 'Fine'; $b.Static = $true
        $rows = $Ui::RowCard([UpdateWindowsApp.CardRow[]]@($a, $b))
        $rows.Buttons.Count | Should -Be 1
        $Automation::GetName($rows.Buttons[0]) | Should -Be 'Warning: No backups'
    }
    It 'says sizes and counts as PowerShell does' {
        foreach ($n in 0, 5MB, 1023MB, 1GB, 70.7GB) { $Ui::Size($n) | Should -Be (Format-Size $n) }
        foreach ($n in 0, 1, 2) { $Ui::Count($n, 'copy', 'copies') | Should -Be (Format-Count $n 'copy' 'copies') }
    }
    It 'writes an error in a handler to the log instead of ending the program, and says it after a click' {
        $b = $Ui::Button('x', $null, [char]0)
        $Ui::On($b, 'Here', [Action]{ throw 'oops' })
        { Invoke-Click $b } | Should -Not -Throw
        Get-Errors | Should -Match 'Here: .*oops'
        $said.Count | Should -Be 1
        $said[0] | Should -BeLike "That didn't finish: *oops*Some of it may already be done*"
        $Ui::Try('There', [Action]{ throw 'oops' })
        Get-Errors | Should -Match 'There: .*oops'
        $said.Count | Should -Be 1
    }
    It 'gets errors of work that goes on after the click too, and takes no second click meanwhile' {
        $work = New-Object 'System.Threading.Tasks.TaskCompletionSource[bool]'
        $script:clicks = 0
        $b = $Ui::Button('x', $null, [char]0)
        $Ui::On($b, 'Later', [Func[Threading.Tasks.Task]]{ $script:clicks++; $work.Task })
        Invoke-Click $b; Invoke-Click $b
        $clicks | Should -Be 1
        $work.SetException((New-Object InvalidOperationException 'late'))
        Wait-Ui { $said.Count }
        $said[0] | Should -BeLike "That didn't finish: late*"
        Get-Errors | Should -Match 'Later: .*late'
        Invoke-Click $b
        $clicks | Should -Be 2
        Wait-Ui; [void](Get-Errors)
    }
    It 'ends silently what was left' {
        $b = $Ui::Button('x', $null, [char]0)
        $gone = New-Object 'System.Threading.Tasks.TaskCompletionSource[bool]'; $gone.SetCanceled()
        $Ui::On($b, 'Here', [Func[Threading.Tasks.Task]]{ $gone.Task })
        Invoke-Click $b; Wait-Ui
        Get-Errors | Should -Be ''
        $said.Count | Should -Be 0
    }
    It 'has the taskbar name of the installer and the launcher' {
        foreach ($f in 'launcher\Launcher.cs', 'installer\setup.iss') { [IO.File]::ReadAllText("$RepoRoot\$f") | Should -Match "[`"']$([regex]::Escape($Ui::Taskbar))[`"']" }
    }
}

Describe 'A page alone in a window' {
    BeforeEach { $script:said = @(); $Message::Answer = { param($Text) $script:said += $Text; $script:answer } }
    AfterEach { $Message::Answer = $null; $Ui::Open.Count | Should -Be 0; Get-Errors | Should -Be '' }
    It 'closes with its Close button, on Esc and with the window' {
        foreach ($how in 'button', 'esc', 'window', 'page') {
            $p = New-List
            $w = New-Object UpdateWindowsApp.PageWindow $p, $false
            $w.Window.Title | Should -Be 'Update Windows - unused apps'
            $done = $w.Open($null)
            Wait-Ui { $p.Filled }
            "$($p.CloseButton.Visibility) $($p.CloseButton.IsCancel) $($p.Alone)" | Should -Be 'Visible True True'
            switch ($how) {
                'button' { Invoke-RealClick $p.CloseButton }
                'esc' { Send-Key $w.Window 'Escape' $p.List | Should -BeTrue }
                'window' { $w.Window.Close() }
                'page' { $p.Close() }
            }
            Wait-App $done | Out-Null
            $p.IsGone | Should -BeTrue
            $p.Gone.IsCancellationRequested | Should -BeTrue
        }
    }
    It 'says Closing with a spinner, and is gone in a moment' -Skip:(-not [bool]((Add-Type -AssemblyName PresentationFramework -PassThru) -and [Windows.SystemParameters]::ClientAreaAnimation)) {
        [UpdateWindowsApp.HostWindow]::Quick = $false
        try {
            $w = New-Object UpdateWindowsApp.PageWindow (New-List), $false
            $done = $w.Open($null)
            Wait-Ui { $w.Page.Filled }
            $w.Window.Close()
            Wait-Ui { (Get-TestTexts $w.Window.Content) -contains 'Closing...' }
            $w.Leaving | Should -BeTrue
            $w.Window.Close()   # once more changes nothing
            Wait-App $w.Show((New-List)) | Out-Null   # and nothing opens any more
            Wait-App $done | Out-Null
            $w.Window.IsVisible | Should -BeFalse
        } finally { [UpdateWindowsApp.HostWindow]::Quick = $true }
    }
    It 'stays while it says so' {
        $p = New-List
        $w = New-Object UpdateWindowsApp.PageWindow $p, $false
        $done = $w.Open($null)
        Wait-Ui { $p.Filled }
        $p.Stays = $true
        $w.Window.Close(); $p.Close(); Wait-Ui
        Wait-App $w.TryClose() | Should -BeFalse
        $w.Window.IsVisible | Should -BeTrue
        $p.Stays = $false
        Wait-App $w.TryClose() | Should -BeTrue
        Wait-App $done | Out-Null
    }
    It 'opens another page in a window over it' {
        $p = New-List
        $w = New-Object UpdateWindowsApp.PageWindow $p, $false
        $done = $w.Open($null)
        Wait-Ui { $p.Filled }
        $over = New-TextPage 'Step logs'
        $second = $p.Host.Show($over)
        Wait-Ui { $over.Filled }
        $over.Window.Owner | Should -Be $w.Window
        $over.Close()
        Wait-App $second | Out-Null
        $w.Window.Close(); Wait-App $done | Out-Null
    }
    It 'changes to the other theme' {
        $w = New-Object UpdateWindowsApp.PageWindow (New-List), $false
        $w.Window.Background.Color.ToString() | Should -Be '#FFF3F3F3'
        $w.Window.Tag = $true
        [UpdateWindowsApp.Theme]::Update($w.Window)
        $w.Window.Background.Color.ToString() | Should -Be '#FF202020'
        $w.Window.Close()
    }
}

Describe 'Pages over the main window''s own' {
    BeforeEach { New-Main }
    AfterEach {
        foreach ($w in $Ui::Open) { if ($w.Owner) { $w.Close() } }
        Wait-App $main.TryClose() | Should -BeTrue
        Wait-App $mainShown | Out-Null
        $Ui::Open.Count | Should -Be 0
        Get-Errors | Should -Be ''
    }
    It 'shows one, and goes back to what was clicked' {
        $script:changes = 0
        $main.Pages.add_Changed({ $script:changes++ })
        $p = New-TextPage 'Step logs'
        $p.FirstFocus = $p.Text
        $open = $main.Show($p)
        $p.Root.Parent.IsHitTestVisible | Should -BeFalse   # the second click of a double click
        Wait-Ui { $p.Filled }
        Get-Focus | Should -Be $p.Text
        # Only a way back at the top: no Close, and no empty bar.
        "$($p.CloseButton.Visibility)" | Should -Be 'Collapsed'
        $p.Bar.Parent.Parent.Visibility | Should -Be 'Collapsed'
        [void]$p.AddButton('Again', $false)
        $p.Bar.Parent.Parent.Visibility | Should -Be 'Visible'
        Wait-Ui { $p.Root.Parent.IsHitTestVisible }
        $main.Pages.Top | Should -Be $p
        $main.GoBack()
        Wait-App $open | Out-Null
        $main.Pages.Top | Should -BeNullOrEmpty
        $Area.Children.Count | Should -Be 0
        Get-Focus | Should -Be $First
        $changes | Should -Be 2
    }
    It 'goes back to the button that does the same when the first one is gone' {
        $other = $Back
        $main.Pages.BackTo = { param($Page) if ($Page.Entry -eq 'logs') { $other } }.GetNewClosure()
        $p = New-TextPage 'Step logs'; $p.Entry = 'logs'
        Open-Page $p
        $First.IsEnabled = $false
        $p.Close()
        Get-Focus | Should -Be $Back
    }
    It 'keeps the keyboard in the search while the page goes' {
        $p = New-TextPage 'Step logs'
        Open-Page $p
        [Windows.Input.FocusManager]::SetFocusedElement($main.Window, $Search)
        $p.Close()
        Get-Focus | Should -Be $Search
    }
    It 'has one on top of another, and closes the lower one alone' {
        $a = New-TextPage 'A'; $b = New-TextPage 'B'
        Open-Page $a; Open-Page $b
        $a.Root.IsVisible | Should -BeFalse
        $main.Pages.Under($b) | Should -Be $a
        $a.Close()
        $main.Pages.Top | Should -Be $b
        $main.Pages.Under($b) | Should -BeNullOrEmpty
        $b.Close()
        $Area.Children.Count | Should -Be 0
    }
    It 'goes back on Esc, but first closes an open list, and only itself with a button that has IsCancel' {
        $p = New-TextPage 'Step logs'
        $combo = $Ui::Combo(@('a', 'b'), 'a', 'Day'); $p.AddFilter('Day', $combo)
        Open-Page $p
        $combo.IsDropDownOpen = $true
        Send-Key $main.Window 'Escape' $combo | Should -BeTrue
        $combo.IsDropDownOpen | Should -BeFalse
        $p.IsGone | Should -BeFalse
        Send-Key $main.Window 'BrowserBack' | Should -BeTrue
        $p.IsGone | Should -BeTrue
        $p = New-TextPage 'Again'
        $cancel = $p.AddButton('Cancel', $false); $cancel.IsCancel = $true
        Open-Page $p
        Invoke-RealClick $cancel
        $p.IsGone | Should -BeTrue
        $main.Window.IsVisible | Should -BeTrue
        $main.Leaving | Should -BeFalse
    }
    It 'stays, and the window with it, until the question is answered with yes' {
        $p = New-Object TestPage
        $p.Answers = { param($Page) $script:asks++; $Page.Ask('Save?', 'Save', $null, $null, 'Question') }
        $script:asks = 0
        Open-Page $p
        $first = $main.CloseViews()
        Wait-Ui { Get-Asked }
        Wait-App $main.CloseViews() | Should -BeFalse   # it asks already
        $main.Window.Close(); $p.Close(); Wait-Ui
        $asks | Should -Be 1
        Invoke-RealClick (Get-Button (Get-Asked) 'Cancel')
        Wait-App $first | Should -BeFalse
        $main.Window.Close()
        Wait-Ui { Get-Asked }
        Invoke-RealClick (Get-Button (Get-Asked) 'Cancel')
        Wait-Ui { -not (Get-Asked) }
        Wait-Ui
        "$($asks) $($main.Window.IsVisible) $($main.Leaving) $($p.IsGone)" | Should -Be '2 True False False'
        $main.Window.Close()
        Wait-Ui { Get-Asked }
        Invoke-RealClick (Get-Button (Get-Asked) 'Save')
        Wait-App $mainShown | Out-Null
        $p.IsGone | Should -BeTrue
    }
    It 'works without stopping the rest, and drops the answer when the page is left' {
        $p = New-TextPage 'Step logs'; $p.FirstFocus = $p.Text
        Open-Page $p
        $work = New-Object 'System.Threading.Tasks.TaskCompletionSource[string]'
        $busy = Start-Work $p $work.Task
        "$($p.Root.IsEnabled) $($Search.IsEnabled) $($p.IsBusy)" | Should -Be 'False True True'
        Get-Focus | Should -Be $Back
        $work.SetResult('done')
        Wait-App $busy | Should -Be 'done'
        "$($p.Root.IsEnabled) $($p.IsBusy)" | Should -Be 'True False'
        Get-Focus | Should -Be $p.Text

        $work = New-Object 'System.Threading.Tasks.TaskCompletionSource[string]'
        $busy = Start-Work $p $work.Task
        $p.Close()
        $left = $null; try { [void](Wait-App $busy) } catch { $left = $_.Exception.GetBaseException() }
        $left | Should -BeOfType ([OperationCanceledException])
        $work.SetException((New-Object InvalidOperationException 'too late'))
        Wait-Ui { Test-Path "$LogRoot\window-errors.log" }
        Get-Errors | Should -Match 'Step logs \(left\).*too late'
    }
    It 'gives an error of the work to who waits for it' {
        $p = New-TextPage 'Step logs'
        Open-Page $p
        $work = New-Object 'System.Threading.Tasks.TaskCompletionSource[string]'
        $busy = Start-Work $p $work.Task
        $work.SetException((New-Object InvalidOperationException 'no luck'))
        { Wait-App $busy } | Should -Throw '*no luck*'
        $p.Root.IsEnabled | Should -BeTrue
    }
    It 'says when filling it went wrong' {
        $script:said = @(); $Message::Answer = { param($Text) $script:said += $Text }
        try {
            $p = New-Object TestPage
            $p.Fills = { throw 'no disk' }
            Open-Page $p
            $said[0] | Should -BeLike "That didn't work: *no disk*Try it once more*"
            Get-Errors | Should -Match 'no disk'
        } finally { $Message::Answer = $null }
    }
    It 'asks once about changes that are not applied' {
        $script:answer = 'Cancel'; $Message::Answer = { param($Text, $Buttons) $script:said = "$Buttons $Text"; $script:answer }
        try {
            $p = New-Object TestPage
            $p.Changes = 2; $script:applied = 0
            $p.Applies = { $script:applied++; $true }
            Open-Page $p
            Wait-App $main.CloseViews() | Should -BeFalse
            $said | Should -Be "YesNoCancel Apply your changes?`n`n2 changes not applied yet."
            $script:answer = 'Yes'
            Wait-App $main.CloseViews() | Should -BeTrue
            $applied | Should -Be 1
        } finally { $Message::Answer = $null }
    }
    It 'stops its timers when it is closed' {
        $p = New-TextPage 'Step logs'
        $script:ticks = 0
        $timer = $p.Every(0.02, 'Test', { $script:ticks++ })
        Open-Page $p
        Wait-Ui { $ticks -ge 2 }
        $p.Close()
        $timer.IsEnabled | Should -BeFalse
    }
    It 'leaves nothing behind after many' {
        $gone = New-Object Collections.ArrayList
        $kept = New-Row @('kept')   # somebody keeps a row: that isn't the page
        & {
            for ($i = 0; $i -lt 12; $i++) {
                $p = New-List
                $Ui::On($p.AddButton('Do it', $false, $true), 'Test', [Action]{ })
                Set-Rows $p $kept
                $p.Sort(0, $true)
                [void]$gone.Add((New-Object WeakReference $p))
                Open-Page $p
                $p.Close()
            }
        }
        Remove-Variable p -ErrorAction SilentlyContinue
        Wait-Ui -Seconds 10 { [GC]::Collect(); [GC]::WaitForPendingFinalizers(); @($gone | Where-Object IsAlive).Count -le 2 }
        $Area.Children.Count | Should -Be 0
    }
}

Describe 'The programs of Windows that the program starts' {
    BeforeAll { $App = [UpdateWindowsApp.App] }
    It 'are found where Windows has them: <Name>' -ForEach @(@{ Name = 'taskschd.msc' }, @{ Name = 'cmd' }, @{ Name = 'explorer.exe' }) {
        $App::Program($Name) | Should -BeLike "$env:windir\*"
        $App::Program($Name) | Should -Exist
    }
    It 'are not looked for elsewhere: <Name>' -ForEach @(@{ Name = 'no-such-program.exe' }, @{ Name = '..\x.exe' }, @{ Name = 'C:x.exe' }, @{ Name = '\x.exe' }) { { $App::Program($Name) } | Should -Throw '*Windows has no program*' }
    It 'keep a full path' { $App::Program('C:\a b\c.exe') | Should -Be 'C:\a b\c.exe' }
    It 'get texts with every kind of quote doubled' { [UpdateWindowsApp.CommandPage]::Quoted("a'b$([char]0x2019)c") | Should -Be "a''b$([char]0x2019)$([char]0x2019)c" }
}
