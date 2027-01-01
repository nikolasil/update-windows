# The windows of a run and of a single command in "Update Windows.exe" (launcher\RunWindow.cs, CommandPage.cs). Off the screen;
# the runs are stand-ins, and nothing restarts.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $Ui = [UpdateWindowsApp.Ui]; $Message = [UpdateWindowsApp.Message]; $RunWindow = [UpdateWindowsApp.RunWindow]; $Runs = [UpdateWindowsApp.Runs]
    $Ui::OffScreen = $true
    [UpdateWindowsApp.HostWindow]::Quick = $true
    $Runs::LockName = "Local\UpdateWindowsTest-$PID"
    $wasStart = $RunWindow::StartRun; $wasShutdown = $RunWindow::Shutdown
    function Wait-Idle { [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    function Wait-Until([scriptblock]$When, [int]$Seconds = 40) {
        $end = [datetime]::UtcNow.AddSeconds($Seconds)
        while (-not (& $When) -and [datetime]::UtcNow -lt $end) { Start-Sleep -Milliseconds 20; Wait-Idle }
        & $When
    }
    function Invoke-Click($Button) { $Button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))); Wait-Idle }
    # A run going on, as far as the window can tell.
    function Start-FakeRun { $script:lock = New-Object Threading.Mutex $false, $Runs::LockName }
    function Stop-FakeRun { if ($script:lock) { $script:lock.Dispose(); $script:lock = $null } }
    # What a run writes for its window ($Steps: name, state, note).
    function Write-View([object[]]$Steps, [hashtable]$More = @{}) {
        $v = [ordered]@{ Run = 'x'; Process = $PID; Kind = 'run'; Phase = ''; Log = ''; Steps = @($Steps | ForEach-Object { [ordered]@{ Name = $_[0]; State = $_[1]; Note = $_[2] } }); Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
        foreach ($k in $More.Keys) { $v[$k] = $More[$k] }
        $Run.View = $v; Save-RunView; $Run.View = $null
    }
    # The window's page; $Options null: it follows the run going on.
    function Open-Run([string[]]$Options, [switch]$Fresh) {
        if ($Fresh) { $script:p = New-Object UpdateWindowsApp.RunPage (, $Options) } else { $script:p = New-Object UpdateWindowsApp.RunPage (, [string[]]$null) }
        $script:w = New-Object UpdateWindowsApp.PageWindow $p, $false
        [void]$w.Open($null)
        [void](Wait-Until { $p.Filled } 10)
    }
    # A row of the list, as the texts in it, and whether it has a spinner.
    function Get-Row([string]$Name) {
        $row = @($p.Steps.Children | Where-Object { $_.Children[1].Text -eq $Name })[0]
        @{ Icon = $row.Children[0]; Name = $row.Children[1]; Note = $row.Children[2]; Spinner = $row.Children.Count -gt 3 }
    }
}
AfterAll {
    $RunWindow::StartRun = $wasStart; $RunWindow::Shutdown = $wasShutdown
    $Message::Answer = $null; $Ui::OffScreen = $false; [UpdateWindowsApp.HostWindow]::Quick = $false
    Remove-TestFolder
}

Describe 'The run''s window of the program' {
    BeforeEach {
        $script:asked = New-Object Collections.ArrayList; $script:reply = 'No'; $script:shut = New-Object Collections.ArrayList; $script:code = 0
        $Message::Answer = { [void]$script:asked.Add($args[0]); $script:reply }
        $RunWindow::StartRun = { param($Arguments) throw "started: $Arguments" }
        $RunWindow::Shutdown = { throw 'in another thread' }
        Remove-Item -LiteralPath (Get-RunViewPath) -Force -ErrorAction SilentlyContinue
        Start-FakeRun
    }
    AfterEach {
        if ($p -and -not $p.IsGone) { $p.Close(); Wait-Idle }
        Stop-FakeRun
        $log = Join-Path $LogRoot 'window-errors.log'
        if (Test-Path $log) { $text = [IO.File]::ReadAllText($log); Remove-Item $log; $text | Should -BeNullOrEmpty }
    }

    It 'shows the steps while it goes on, and how far it is on the taskbar' {
        Write-View @() @{ Phase = 'Looking around...' }
        Open-Run
        $w.Window.Title | Should -Be 'Update Windows - run'
        $p.Lead.Text | Should -Be 'Looking around...'
        "$($w.Window.TaskbarItemInfo.ProgressState)" | Should -Be 'Indeterminate'
        Write-View @(@('winget apps', 'OK', '2 updated'), @('npm', 'running', ''), @('WSL', 'waiting', ''), @('Backups', 'waiting', ''))
        $p.Look()
        $p.Head.Text | Should -Be 'Updating this PC'
        $p.Lead.Text | Should -BeLike '1 of 4 steps done. Now: npm*'
        $p.Progress.Value | Should -Be 1
        $w.Window.TaskbarItemInfo.ProgressValue | Should -Be 0.25
        (Get-Row 'npm').Spinner | Should -BeTrue
        (Get-Row 'npm').Note.Text | Should -Be 'Working on it...'
        (Get-Row 'winget apps').Note.Text | Should -Be '2 updated'
        (Get-Row 'WSL').Name.ToolTip | Should -Be (Get-StepHelp 'WSL')
        Write-View @(@('winget apps', 'OK', '2 updated'), @('npm', 'FAILED (exit code 1)', ''), @('WSL', 'waiting', ''), @('Backups', 'waiting', ''))
        $p.Look()
        (Get-Row 'npm').Spinner | Should -BeFalse
        (Get-Row 'npm').Note.Text | Should -Be 'Failed (exit code 1)'
        [Windows.Automation.AutomationProperties]::GetName((Get-Row 'npm').Icon) | Should -Be 'Failed'
        $p.Steps.Children.Count | Should -Be 4
    }
    It 'says "<Head>" when <Case>' -ForEach @(
        @{ Case = 'all went well'; Steps = @(, @('a', 'OK', '')); More = @{ Health = 93 }; Head = 'Finished'; Lead = 'Everything went well. PC health: 93 out of 100.' }
        @{ Case = 'some warned'; Steps = @(@('a', 'OK', ''), @('b', 'OK (warnings)', 'x')); More = @{ Restart = $true }; Head = 'Finished'; Lead = 'Worth a look: b.*Restart the PC*' }
        @{ Case = 'one failed'; Steps = @(@('a', 'OK', ''), @('b', 'FAILED (x)', '')); More = @{}; Head = 'Finished, but 1 step failed'; Lead = 'What failed: b.' }
        @{ Case = 'it was stopped'; Steps = @(@('a', 'OK', ''), @('b', 'skipped', 'stopped by you')); More = @{ Outcome = 'stopped' }; Head = 'Stopped'; Lead = 'The steps that were done stay done*' }
        @{ Case = 'it could not start'; Steps = @(); More = @{ Outcome = 'cancelled'; Messages = @('No internet.') }; Head = "The run didn't start"; Lead = 'No internet. Nothing was changed.' }
        @{ Case = 'a check found updates'; Steps = @(@('a', 'OK', '2 available'), @('b', 'OK', 'up to date')); More = @{ Kind = 'check' }; Head = 'There are updates'; Lead = 'a. Nothing was installed*' }
        @{ Case = 'a check found none'; Steps = @(, @('b', 'OK', 'up to date')); More = @{ Kind = 'check' }; Head = 'Everything checked is up to date'; Lead = 'Nothing was installed.' }
    ) {
        Write-View $Steps ($More + @{ Done = $true; Report = 'C:\r.html' })
        Open-Run
        $p.Head.Text | Should -Be $Head
        $p.Lead.Text | Should -BeLike $Lead
        $p.HasEnded | Should -BeTrue
        "$($p.Spinner.Visibility) $($p.StopButton.Visibility) $($p.ReportButton.Visibility)" | Should -Be 'Collapsed Collapsed Visible'
        "$($p.RestartButton.Visibility)" | Should -Be $(if ($More.Restart) { 'Visible' } else { 'Collapsed' })
        "$($p.KeepButton.Visibility)" | Should -Be 'Collapsed'
    }
    It 'knows every step''s explanation' {
        foreach ($s in $StepHelp.Keys) { $RunWindow::StepHelp($s) | Should -Be $StepHelp[$s] }
        $RunWindow::StepHelp('pip (Python 3.12)') | Should -Be $StepHelp['pip']
        $RunWindow::StepHelp('My own') | Should -Be ''
    }
    It 'follows the transcript, without its head, its foot and lines that only draw progress' {
        Open-Run
        $log = Join-Path $TestTemp 'follow.log'
        $star = '*' * 22; $word = -join [char[]](0x395, 0x3BB)   # a Greek word, cut in the middle of a letter below
        $all = [Text.Encoding]::UTF8.GetBytes("$star`r`nWindows PowerShell transcript start`r`n$star`r`n=== npm ===`r`n$word`r`n  \`r`n$([char]0x2588)$([char]0x2592) 50%`r`nlast`r`n$star`r`nend`r`n$star`r`n")
        $cut = [Text.Encoding]::UTF8.GetByteCount("$star`r`nWindows PowerShell transcript start`r`n$star`r`n=== npm ===`r`n") + 1
        [IO.File]::WriteAllBytes($log, [byte[]]$all[0..($cut - 1)])
        $p.Follow($log)
        $p.Text.Text | Should -Be "=== npm ===`r`n"
        [IO.File]::WriteAllBytes($log, $all)
        $p.Follow($log)
        $p.Text.Text | Should -Be "=== npm ===`r`n$word`r`nlast`r`n"
        Invoke-Click $p.DetailsButton
        "$($p.Text.Visibility) $($p.Scroll.Visibility) $($p.DetailsButton.Content)" | Should -Be 'Visible Collapsed Show the steps'
        Invoke-Click $p.DetailsButton
        "$($p.Text.Visibility) $($p.Scroll.Visibility) $($p.DetailsButton.Content)" | Should -Be 'Collapsed Visible Show details'
    }
    It 'keeps a line of stars that a step prints itself' {
        Open-Run
        $log = Join-Path $TestTemp 'stars.log'; $star = '*' * 30
        Set-Content $log @($star, 'head', $star, 'a', $star, 'its own', $star, 'b', 'c', $star, 'foot', 'time', $star)
        [void]$p.Follow($log)
        $p.Text.Text -split "`r`n" | Where-Object { $_ } | Should -Be @('a', $star, 'its own', $star, 'b', 'c')
    }
    It 'shows only the end of a very long log, soon' {
        Open-Run
        $log = Join-Path $TestTemp 'long.log'; $star = '*' * 30
        [IO.File]::WriteAllText($log, "$star`r`nhead`r`n$star`r`n" + ("a line of the log that is not short at all`r`n" * 700000) + "the last one`r`n")
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $p.Follow($log) | Should -BeTrue
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 5
        $p.Follow($log) | Should -BeFalse
        $p.Text.Text | Should -BeLike "(Only the last part is shown. All of it is in $log)*the last one`r`n"
        $p.Text.Text.Length | Should -BeLessThan 600000
        foreach ($i in 1..4) { [IO.File]::AppendAllText($log, ("more of it, again and again`r`n" * 15000) + "end $i`r`n"); [void]$p.Follow($log) }
        $p.Text.Text | Should -BeLike "(Only the last part*end 4`r`n"
        $p.Text.Text.Length | Should -BeLessThan 1200000
    }
    It 'waits for the run that is just starting, instead of showing the end of the last one' {
        Write-View @(, @('old one', 'FAILED (x)', '')) @{ Done = $true; Process = 1 }
        $script:p = New-Object UpdateWindowsApp.RunPage (, [string[]]$null)
        $script:w = New-Object UpdateWindowsApp.PageWindow $p, $false
        [void]$w.Open($null)
        $p.Look()
        $p.HasEnded | Should -BeFalse
        $p.Steps.Children.Count | Should -Be 0
        Write-View @(, @('new one', 'running', '')) @{ Run = 'y' }
        $p.Look()
        (Get-Row 'new one').Spinner | Should -BeTrue
    }
    It 'says so when the run ends without a word, or when there is none' {
        Write-View @(@('npm', 'running', ''), @('Backups', 'waiting', ''), @('Windows Update', 'OK', 'nothing'))
        Open-Run
        Stop-FakeRun
        $p.Look()
        $p.Head.Text | Should -Be 'The run ended too early'
        $p.Lead.Text | Should -BeLike 'It was ended from outside*'
        # Where it was, and nothing that looks as if it still goes on.
        $npm = Get-Row 'npm'; $backups = Get-Row 'Backups'
        $npm.Spinner | Should -BeFalse
        "$($npm.Note.Text), $([Windows.Automation.AutomationProperties]::GetName($npm.Icon)); $($backups.Note.Text), $([Windows.Automation.AutomationProperties]::GetName($backups.Icon)); $((Get-Row 'Windows Update').Note.Text)" | Should -Be "Didn't finish, Didn't finish; Not run, Not run; nothing"
        $p.Close(); Wait-Idle
        Remove-Item -LiteralPath (Get-RunViewPath)
        Open-Run
        $p.Head.Text | Should -Be 'No run is going on'
    }
    It 'says about how long it still takes, from what the steps usually take' {
        $wasNow = $RunWindow.Assembly.GetType('UpdateWindowsApp.RunPage')::Now
        try {
            $Run.View = @{}; Set-RunViewSteps @('a', 'b', 'c') @{ a = 4; b = 5.4 }; $steps = $Run.View.Steps; $Run.View = $null
            $steps[0].State = 'running'
            $all = [ordered]@{ Run = 'x'; Process = $PID; Kind = 'run'; Phase = ''; Log = ''; Steps = $steps; Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
            $Run.View = $all; Save-RunView; $Run.View = $null
            $at = [datetime]::UtcNow
            [UpdateWindowsApp.RunPage]::Now = { $at }.GetNewClosure()
            Open-Run
            $p.Lead.Text | Should -BeLike '0 of 3 steps done, about 10 minutes left. Now: a*'
            [UpdateWindowsApp.RunPage]::Now = { $at.AddMinutes(3) }.GetNewClosure()
            [IO.File]::SetLastWriteTimeUtc((Get-RunViewPath), $at.AddSeconds(5))
            $p.Look()
            $p.Lead.Text | Should -BeLike '0 of 3 steps done, about 7 minutes left. Now: a*'
        } finally { [UpdateWindowsApp.RunPage]::Now = $wasNow }
    }
    It 'counts steps that run side by side once, by the one after which the run takes longest' {
        $wasNow = $RunWindow.Assembly.GetType('UpdateWindowsApp.RunPage')::Now
        try {
            $steps = foreach ($s in @('a', 'running', 4, 6), @('b', 'running', 9, 0.5), @('c', 'running', 1, 0), @('d', 'running', 1, 0), @('e', 'running', 0, 0), @('f', 'waiting', 6, 0)) { [ordered]@{ Name = $s[0]; State = $s[1]; Note = ''; Usual = $s[2]; Rest = $s[3] } }
            $Run.View = [ordered]@{ Run = 'x'; Process = $PID; Kind = 'run'; Phase = ''; Log = ''; Steps = @($steps); Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
            Save-RunView; $Run.View = $null
            $at = [datetime]::UtcNow
            [UpdateWindowsApp.RunPage]::Now = { $at }.GetNewClosure()
            Open-Run
            $p.Lead.Text | Should -Be '0 of 6 steps done, about 10 minutes left. Now: a, b, c and 2 more.'
            # One that takes longer than usual doesn't hide what comes after it.
            [UpdateWindowsApp.RunPage]::Now = { $at.AddMinutes(5) }.GetNewClosure()
            [IO.File]::SetLastWriteTimeUtc((Get-RunViewPath), $at.AddSeconds(5))
            $p.Look()
            $p.Lead.Text | Should -BeLike '*about 6 minutes left*'
        } finally { [UpdateWindowsApp.RunPage]::Now = $wasNow }
    }
    It 'brings a step that starts into view, among many' {
        $rows = @(1..40 | ForEach-Object { , @("step $_", 'waiting', '') })
        Write-View $rows
        Open-Run
        $rows[34][1] = 'running'; $rows[35][1] = 'running'
        Write-View $rows
        [IO.File]::SetLastWriteTimeUtc((Get-RunViewPath), [datetime]::UtcNow.AddSeconds(5))
        $p.Look(); Wait-Idle
        $p.Scroll.VerticalOffset | Should -BeGreaterThan 100
        $was = $p.Scroll.VerticalOffset
        # And leaves the list where the reader put it as long as nothing else starts.
        $p.Scroll.ScrollToTop(); Wait-Idle
        [IO.File]::SetLastWriteTimeUtc((Get-RunViewPath), [datetime]::UtcNow.AddSeconds(9))
        $p.Look(); Wait-Idle
        $p.Scroll.VerticalOffset | Should -Be 0
    }
    It 'says that all steps going on are stopped' {
        Write-View @(@('npm', 'running', ''), @('WSL', 'running', ''))
        Open-Run
        Invoke-Click $p.StopButton
        $asked[-1] | Should -BeLike 'Stop the run?*The 2 steps going on now are stopped where they are*'
    }
    It 'names the one step of a run of one, next to the lists of apps' {
        $steps = foreach ($s in @('What is installed, before', 'running', $true), @('npm', 'waiting', $false), @('What is installed, after', 'waiting', $true)) { $x = [ordered]@{ Name = $s[0]; State = $s[1]; Note = '' }; if ($s[2]) { $x.Internal = $true }; $x }
        $Run.View = [ordered]@{ Run = 'x'; Process = $PID; Kind = 'run'; Phase = ''; Log = ''; Steps = @($steps); Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
        Save-RunView; $Run.View = $null
        Open-Run
        $p.Head.Text | Should -Be 'Running: npm'
    }
    It 'puts what needs a look first at the end' {
        Write-View @(@('a', 'OK', ''), @('b', 'OK (warnings)', 'x'), @('c', 'OK', ''), @('d', 'FAILED (y)', '')) @{ Done = $true }
        Open-Run
        @($p.Steps.Children | ForEach-Object { $_.Children[1].Text }) | Should -Be @('d', 'b', 'a', 'c')
    }
    It 'shows another run that got in first, and says when its own was ended from outside' {
        # Its own ends at once, without having written anything.
        $RunWindow::StartRun = { $x = Start-Process cmd.exe '/c exit 0' -WindowStyle Hidden -PassThru; [void]$x.Handle; $x.WaitForExit(); $x }
        Stop-FakeRun
        Open-Run @('-Check') -Fresh
        $p.HasEnded | Should -BeTrue
        $p.Lead.Text | Should -BeLike 'It was ended from outside, or something went wrong*'
        $p.Close(); Wait-Idle
        $script:p = New-Object UpdateWindowsApp.RunPage (, [string[]]@('-Check'))
        Start-FakeRun
        $script:w = New-Object UpdateWindowsApp.PageWindow $p, $false; [void]$w.Open($null); [void](Wait-Until { $p.Filled } 10)
        $p.Worker | Should -BeNullOrEmpty     # now following the other one
        $p.HasEnded | Should -BeFalse
    }
    It 'takes no notice of what an earlier run left behind' {
        Write-View @(, @('old', 'OK', '')) @{ Done = $true }
        $RunWindow::StartRun = { $x = Start-Process powershell.exe '-NoProfile -Command Start-Sleep 30' -WindowStyle Hidden -PassThru; [void]$x.Handle; $x }
        Stop-FakeRun
        Open-Run @('-Check') -Fresh
        $worker = $p.Worker.Id
        try {
            $p.Look()
            $p.Head.Text | Should -Be 'Getting ready'
            $p.Steps.Children.Count | Should -Be 0
            # Closing the window doesn't end the run, and asks nothing.
            $p.Close(); Wait-Idle
            $asked.Count | Should -Be 0
            Get-Process -Id $worker | Should -Not -BeNullOrEmpty
        } finally { Get-CimInstance Win32_Process -Filter "ParentProcessId = $worker" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Stop-Process -Id $worker -Force -ErrorAction SilentlyContinue }
    }
    It 'starts no second run while one goes on, and says so when one cannot be started' {
        Open-Run @('-Check') -Fresh   # (StartRun would throw)
        $p.HasEnded | Should -BeFalse
        $p.Close(); Wait-Idle
        Stop-FakeRun
        Open-Run @('-Only', 'Disk cleanup', 'a "b"') -Fresh
        $p.Head.Text | Should -Be 'The run ended too early'
        $p.Lead.Text | Should -BeLike "It couldn't be started: *-File `"$RepoRoot\update.ps1`" -Windowed -Only `"Disk cleanup`" `"a b`"*"
        Remove-Item (Join-Path $LogRoot 'window-errors.log')
    }
    It 'gives the options to update.ps1 the way Start-HiddenRun does' {
        Mock Start-Process { $script:line = $ArgumentList; Get-Process -Id $PID }
        foreach ($o in @(, @()), @(, @('-Check')), @(, @('-Only', 'Disk cleanup', '-Skip', 'a,b'))) {
            [void](Start-HiddenRun $RepoRoot $o[0])
            $RunWindow::Arguments([string[]]$o[0]) | Should -Be $script:line
        }
    }
    It 'reads how the run is going only when it said something new, and a broken file again' {
        Write-View @(, @('npm', 'running', ''))
        $file = Get-RunViewPath
        [IO.File]::SetLastWriteTimeUtc($file, [datetime]::new(2026, 12, 1, 3, 0, 1))
        Open-Run
        $p.Progress.Value | Should -Be 0
        Write-View @(, @('npm', 'OK', ''))
        [IO.File]::SetLastWriteTimeUtc($file, [datetime]::new(2026, 12, 1, 3, 0, 1))   # looks the same
        $p.Look()
        $p.Progress.Value | Should -Be 0
        $good = [IO.File]::ReadAllText($file)
        [IO.File]::WriteAllText($file, $good.Substring(0, 60))
        [IO.File]::SetLastWriteTimeUtc($file, [datetime]::new(2026, 12, 1, 3, 0, 2))
        $p.Look()
        $p.Progress.Value | Should -Be 0
        [IO.File]::WriteAllText($file, $good)
        [IO.File]::SetLastWriteTimeUtc($file, [datetime]::new(2026, 12, 1, 3, 0, 2))
        $p.Look()
        $p.Progress.Value | Should -Be 1
    }
    It 'asks before it stops the run' {
        Write-View @(, @('npm', 'running', ''))
        @{ Step = 'npm'; Number = 2; Total = 5; StepStarted = (Get-Date).AddMinutes(-3).ToString('s') } | ConvertTo-Json | Set-Content (Join-Path $LogRoot 'state\progress.json')
        $stop = Join-Path $LogRoot 'state\stop-requested'
        Open-Run
        Invoke-Click $p.StopButton
        $asked[-1] | Should -BeLike 'Stop the run?*It''s on step 2 of 5, npm (3 min so far). That step is stopped where it is*'
        Test-Path $stop | Should -BeFalse
        $script:reply = 'Yes'
        Invoke-Click $p.StopButton
        Test-Path $stop | Should -BeTrue
        "$($p.StopButton.Content) $($p.StopButton.IsEnabled)" | Should -Be 'Stopping... False'
        Remove-Item $stop, (Join-Path $LogRoot 'state\progress.json')
    }
    It 'offers to restart, and to call off the restart that comes by itself' {
        # Compiled: the program runs it on another thread, where there's no PowerShell.
        Add-Type -TypeDefinition 'public static class FakeShutdown { public static int Code; public static readonly System.Collections.Generic.List<string> Said = new System.Collections.Generic.List<string>(); public static int Run(string o) { Said.Add(o); return Code; } }'
        $RunWindow::Shutdown = [Delegate]::CreateDelegate([Func[string, int]], [FakeShutdown].GetMethod('Run'))
        $folder = Join-Path $TestTemp 'auto'; New-Item -ItemType Directory -Force $folder | Out-Null
        Set-Content (Join-Path $folder 'settings.psd1') "@{ RestartWhenNeeded = 'never' }"; Set-Content (Join-Path $folder 'settings.local.psd1') "@{ RestartWhenNeeded = 'auto' }"
        [UpdateWindowsApp.App]::Use($folder, (Join-Path $folder 'update-logs'))
        try {
            $view = Join-Path $folder 'update-logs\state'; New-Item -ItemType Directory -Force $view | Out-Null
            Write-View @(, @('a', 'OK', '')) @{ Done = $true; Restart = $true }
            Copy-Item (Get-RunViewPath) $view
            Open-Run
            "$($p.RestartButton.Visibility) $($p.KeepButton.Visibility)" | Should -Be 'Visible Visible'
            Invoke-Click $p.RestartButton
            $asked[-1] | Should -Be 'Restart the PC now? Save your work in other apps first.'
            [FakeShutdown]::Said.Count | Should -Be 0
            [FakeShutdown]::Code = 5
            Invoke-Click $p.KeepButton; [void](Wait-Until { $asked.Count -eq 2 } 5)
            $asked[-1] | Should -BeLike 'No restart is planned right now.*'
            "$($p.KeepButton.Visibility)" | Should -Be 'Visible'
            [FakeShutdown]::Code = 0
            Invoke-Click $p.KeepButton; [void](Wait-Until { $asked.Count -eq 3 } 5)
            $asked[-1] | Should -BeLike 'The PC stays on.*'
            "$($p.KeepButton.Visibility)" | Should -Be 'Collapsed'
            [FakeShutdown]::Said.Clear(); $script:reply = 'Yes'
            Invoke-Click $p.RestartButton; [void](Wait-Until { [FakeShutdown]::Said.Count -eq 2 } 5)
            [FakeShutdown]::Said | Should -Be @('/a', '/r /t 5 /d p:2:17 /c "Restarting to finish installing updates."')
        } finally { [UpdateWindowsApp.App]::Use($RepoRoot, $LogRoot) }
    }
    It 'knows when the run still installs a new version of this program' {
        $folder = Join-Path $TestTemp 'installed'; New-Item -ItemType Directory -Force (Join-Path $folder 'updates') | Out-Null
        Set-Content (Join-Path $folder 'VERSION') '1.8.0'
        [UpdateWindowsApp.App]::Use($folder, $LogRoot)
        try {
            $me = Get-Process -Id $PID
            $RunWindow::Installing($me) | Should -BeFalse
            Set-Content (Join-Path $folder 'updates\UpdateWindows-Setup-1.9.0.exe') ''
            $RunWindow::Installing($me) | Should -BeFalse   # not a copy made by the installer
            Set-Content (Join-Path $folder 'installed.txt') ''
            $RunWindow::Installing($me) | Should -BeTrue
            $RunWindow::Installing($null) | Should -BeFalse
            Set-Content (Join-Path $folder 'VERSION') '1.9.0'
            $RunWindow::Installing($me) | Should -BeFalse
        } finally { [UpdateWindowsApp.App]::Use($RepoRoot, $LogRoot) }
    }
    It 'opens only a report that is a page' {
        $was = [UpdateWindowsApp.App]::Open; $script:opened = @()
        [UpdateWindowsApp.App]::Open = { param($Path) $script:opened += $Path }
        try {
            foreach ($f in 'r.html', 'r.exe') {
                $report = Join-Path $TestTemp $f; Set-Content $report 'x'
                Write-View @(, @('a', 'OK', '')) @{ Done = $true; Report = $report }
                Open-Run
                Invoke-Click $p.ReportButton
                $p.Close(); Wait-Idle
            }
            $script:opened | Should -Be @(Join-Path $TestTemp 'r.html')
        } finally { [UpdateWindowsApp.App]::Open = $was }
    }
    It 'really follows a hidden run of its own' {
        # A stand-in for update.ps1 that writes like a run does.
        Stop-FakeRun
        $copy = Join-Path $TestTemp 'run copy'
        New-Item -ItemType Directory -Force $copy | Out-Null
        Set-Content (Join-Path $copy 'update.ps1') @"
param([switch]`$Windowed, [string[]]`$Only)
. '$PSScriptRoot\TestSetup.ps1'
`$Run.LogRoot = '$($Run.LogRoot)'
Start-RunTranscript
Start-RunView 'run' 'Getting ready...'
Set-RunViewSteps @(`$Only)
Invoke-Step @{ Name = `$Only[0]; Run = { 'hello from the step'; '##note: done it' } }
Stop-RunTranscript
Set-RunView @{ Done = `$true }
Remove-TestFolder
"@
        [UpdateWindowsApp.App]::Use($copy, $LogRoot)
        $RunWindow::StartRun = $wasStart
        try {
            Open-Run @('-Only', 'My step') -Fresh
            Wait-Until { $p.HasEnded } | Should -BeTrue
            $p.Head.Text | Should -Be 'Finished'
            (Get-Row 'My step').Note.Text | Should -Be 'done it'
            $p.Text.Text | Should -BeLike '*hello from the step*'
        } finally { [UpdateWindowsApp.App]::Use($RepoRoot, $LogRoot) }
    }
}

Describe 'A command in the program''s window' {
    BeforeAll {
        # Starts it, and gives what Show gives once the window is closed; $script:c is the page.
        function Start-Command([string]$Command, [switch]$OnlyLooks, $In) {
            $script:result = [UpdateWindowsApp.CommandPage]::Show($In, 'A test', $Command, 'About it.', 'It worked.', $OnlyLooks)
            $area = if ($In) { $In.Pages.Top.Root } else { $Ui::Open[-1].Content.Children[0].Child }
            $script:head = $area.FindName('Head'); $script:lead = $area.FindName('Lead'); $script:text = $area.FindName('Text')
            $script:top = if ($In) { $null } else { $Ui::Open[-1] }
        }
    }
    BeforeEach {
        $script:asked = New-Object Collections.ArrayList; $script:reply = 'No'
        $Message::Answer = { [void]$script:asked.Add($args[0]); $script:reply }
    }
    It 'shows what it prints and whether it went well: <Command>' -ForEach @(
        @{ Command = "Write-Host 'one'; cmd /c 'echo two& echo three 1>&2'; 'four'"; Well = $true; Says = 'one|two|three|four' }
        @{ Command = "cmd /c 'exit 3'"; Well = $false; Says = '(It ended with code 3.)' }
        @{ Command = "Write-Error 'bad luck'; 'after'"; Well = $false; Says = 'bad luck|after' }
        @{ Command = "Write-Host 'OK  ' -NoNewline; Write-Host 'all of it'; 'end'"; Well = $true; Says = 'OK  all of it|end' }
        @{ Command = "throw 'stop'"; Well = $false; Says = 'stop' }
        @{ Command = "`$x = cmd /c 'set /p a= & echo went on'; `$x"; Well = $true; Says = 'went on' }   # a question gets no answer, and doesn't hang
        @{ Command = "Read-Host 'name'"; Well = $false; Says = $null }
        @{ Command = "`$null = 'x'`n" * 4000 + "'the end'"; Well = $true; Says = 'the end' }   # longer than a command line can be
    ) {
        Start-Command $Command
        $top.Title | Should -Be 'Update Windows - a test'
        Wait-Until { $lead.Text -ne 'About it.' } | Should -BeTrue
        $lead.Text | Should -Be $(if ($Well) { 'It worked.' } else { "That didn't go well. What it said is below." })
        if ($Says) { @($text.Text -split "`r`n" | ForEach-Object Trim | Where-Object { $_ }) -join '|' | Should -Be $Says }
        $top.Close()
        $r = Wait-App $result
        "$($r.Well) $($r.GoesOn)" | Should -Be "$Well False"
        $asked.Count | Should -Be 0
    }
    It 'runs the same script as New-CommandScript makes' {
        # (The file it's in has line ends of its own.)
        [UpdateWindowsApp.CommandPage]::Script("'a'`n'b'", "C:\it's.log") -replace "`r" | Should -Be ((New-CommandScript "'a'`n'b'" "C:\it's.log") -replace "`r")
    }
    It 'asks before it is closed too early, and then goes on without it' {
        $mark = Join-Path $TestTemp 'went on.txt'
        Start-Command "'started'; Start-Sleep 3; Set-Content '$mark' x"
        Wait-Until { $text.Text } | Should -BeTrue
        $top.Close(); Wait-Idle; Wait-Idle
        $asked[-1] | Should -BeLike "Close this window?*It goes on by itself, but you won't see how it ends."
        $result.IsCompleted | Should -BeFalse
        $script:reply = 'Yes'
        $top.Close()
        $r = Wait-App $result
        "$($r.Well) $($r.GoesOn)" | Should -Be 'False True'
        Wait-Until { Test-Path $mark } 15 | Should -BeTrue
    }
    It 'starts nothing in a window that is closing' {
        $mark = Join-Path $TestTemp 'started anyway.txt'
        $main = New-Object UpdateWindowsApp.HostWindow 'Main', $false, 900, 600
        $main.Window.Content = $Ui::Load('<Grid><Button x:Name="First" Content="Home"/><Grid x:Name="Area"/></Grid>')
        $main.Pages = New-Object UpdateWindowsApp.PageStack $main, $main.Window.Content.FindName('Area')
        [void]$main.Open($null)
        [void](Wait-App $main.TryClose())
        $r = Wait-App ([UpdateWindowsApp.CommandPage]::Show($main, 'A test', "Set-Content '$mark' x", '', '', $false))
        "$($r.Well) $($r.GoesOn)" | Should -Be 'False False'
        Start-Sleep -Milliseconds 1500
        Test-Path $mark | Should -BeFalse
    }
    It 'ends one that only looks with its page, with what it started, without asking' {
        $main = New-Object UpdateWindowsApp.HostWindow 'Main', $false, 900, 600
        $main.Window.Content = $Ui::Load('<Grid><Button x:Name="First" Content="Home"/><Grid x:Name="Area"/></Grid>')
        $main.Pages = New-Object UpdateWindowsApp.PageStack $main, $main.Window.Content.FindName('Area')
        [void]$main.Open($null)
        Start-Command "`$c = Start-Process ping.exe '-n 60 127.0.0.1' -WindowStyle Hidden -PassThru; `"`$PID `$(`$c.Id)`"; Start-Sleep 60" -OnlyLooks -In $main
        Wait-Until { $text.Text } | Should -BeTrue
        $ids = [int[]]($text.Text.Trim() -split ' ')
        Get-Process -Id $ids | Should -HaveCount 2
        Wait-App $main.CloseViews() | Should -BeTrue
        $r = Wait-App $result
        "$($r.Well) $($r.GoesOn)" | Should -Be 'False False'
        $asked.Count | Should -Be 0
        Wait-Until { -not (Get-Process -Id $ids -ErrorAction SilentlyContinue) } 5 | Should -BeTrue
        $main.Window.Close(); Wait-Idle
    }
}
