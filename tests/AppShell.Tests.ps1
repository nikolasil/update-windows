# The main window of "Update Windows.exe" (launcher\Shell*.cs, Menu*.cs, HomeView.cs): its entries, pages, search and keys, what the
# entries do, and only one window. Off the screen, with answers instead of PowerShell.

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'The program calls the answers from its own code')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $SavedLocal = $env:LOCALAPPDATA; $env:LOCALAPPDATA = Join-Path $TestTemp 'local'   # never this PC's own data
    $Root = Join-Path $TestTemp 'program'
    $LogRoot = $Run.LogRoot = Join-Path $Root 'update-logs'
    $App = [UpdateWindowsApp.App]; $App::Use($Root, $LogRoot)
    $Menu = [UpdateWindowsApp.Menu]; $Ui = [UpdateWindowsApp.Ui]; $Engine = [UpdateWindowsApp.Engine]; $Message = [UpdateWindowsApp.Message]; $One = [UpdateWindowsApp.OneWindow]
    $Automation = [Windows.Automation.AutomationProperties]
    $Ui::OffScreen = $true; [UpdateWindowsApp.HostWindow]::Quick = $true
    $RealLock = [UpdateWindowsApp.Runs]::LockName
    [UpdateWindowsApp.Runs]::LockName = "Local\UpdateWindowsTest-$PID-$(Get-Random)"
    $Saved = @{ Start = $App::Start; Open = $App::Open; Run = [UpdateWindowsApp.MenuActions]::Run; Commands = [UpdateWindowsApp.MenuActions]::Commands }
    $App::Start = { param($o) $global:Did.Add("start $($o -join ' ')") }
    $AsAdmin = [UpdateWindowsApp.AsAdmin]; $Granted = New-TestAnswer $true; $Refused = New-TestAnswer $false
    $App::Admin = $Granted; $AsAdmin::SameAccount = $Granted
    # Windows' question: what is started as administrator, and the answer ($Allow).
    $AsAdmin::Start = {
        param($o, $opens, $began)
        $global:Did.Add("as administrator$(if ($opens) { ', a window' }): $($o -join ' ')")
        if ($global:Allow -and $began) { $began.Invoke() }
        [Threading.Tasks.Task]::FromResult([bool]$global:Allow)
    }
    $App::Open = { param($p) $global:Did.Add("open $p") }
    [UpdateWindowsApp.MenuActions]::Run = { param($f, $a) $global:Did.Add("run $f $a") }
    [UpdateWindowsApp.MenuActions]::Commands = {
        $global:Command = $args[1..5] -join '|'   # (0: the window)
        [Threading.Tasks.Task]::FromResult([UpdateWindowsApp.CommandResult]@{ Well = $true })
    }
    # In place of the real pages (they have tests of their own): ones that say what they were opened for.
    $Pages = [UpdateWindowsApp.MenuActions]::Pages
    foreach ($k in @($Pages.Keys)) {
        $title = if ($k -eq 'settings') { 'Settings' } else { $Menu::Item($k).Title }
        $Pages[$k] = { param($pick) $p = New-Object UpdateWindowsApp.TextPage $title; $p.Text.Text = "$($pick.Run)|$($pick.Name)|$($pick.Step)"; [Threading.Tasks.Task]::FromResult([UpdateWindowsApp.Page]$p) }.GetNewClosure()
    }
    $Message::Answer = { param($text, $buttons) $global:Did.Add("$(if ($buttons -eq 'OK') { 'says' } else { 'asks' }) $text"); $global:Reply }
    $Engine::Fake = {
        param($what, $with)
        $global:Calls.Add("$what $($with -join ' ')".Trim())
        foreach ($k in $global:Answers.Keys) { if ($what -like $k) { $a = $global:Answers[$k]; if ($a -is [scriptblock]) { return & $a }; return $a } }
    }

    # Lets the window's handlers run until $Until is true.
    function Wait-Ui([scriptblock]$Until = { $true }, [int]$Seconds = 8) {
        $end = [datetime]::UtcNow.AddSeconds($Seconds)
        do {
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            if (& $Until) { return }
            Start-Sleep -Milliseconds 5
        } while ([datetime]::UtcNow -lt $end)
        throw "Waited for nothing: $Until"
    }
    function Invoke-Click($Button) { [void][Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Button, @()) }
    function Send-Key($Window, [string]$Key, $Control = $Window) {
        foreach ($on in 'PreviewKeyDown', 'KeyDown') {
            $e = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), ([Windows.PresentationSource]::FromVisual($Window)), 0, ([Windows.Input.Key]$Key)
            $e.RoutedEvent = [Windows.Input.Keyboard]::"${on}Event"
            $Control.RaiseEvent($e)
            if ($e.Handled) { return $true }
        }
        $false
    }
    function New-Data([hashtable]$With = @{}) {
        $d = New-Object UpdateWindowsApp.HomeData
        $d.Stamp = 'a'; $d.StepStamp = 'a'; $d.LastRun = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture); $d.LastSteps = 41; $d.LastUpdates = 1
        foreach ($k in $With.Keys) { $d.$k = $With[$k] }
        $d
    }
    function New-Problem([string]$Step, [string]$Status = 'OK (warnings)', [string]$Note = '') { [UpdateWindowsApp.RunRow]@{ Run = 'x'; Step = $Step; Status = $Status; Note = $Note } }
    function New-Reader { $r = New-Object UpdateWindowsApp.HomeReader; $r.TaskName = "No such task $PID"; $r.TrayShortcut = Join-Path $Root 'tray.lnk'; $r.DesktopShortcuts = [string[]]@(Join-Path $Root 'a.lnk'); $r }
    # The main window as the program makes it, not shown (-Open: shown), on made-up data.
    function New-Shell([switch]$Open, $Data = (New-Data), $At = [NullString]::Value, $Pick) {
        $script:shell = New-Object UpdateWindowsApp.Shell (New-Reader), $false
        $shell.Prepare($Data, $At, $Pick)
        if ($Open) { $script:closed = $shell.Open($null); Wait-Ui { $shell.Steps.Count -and -not @($shell.Places.Values | Where-Object { -not $_.Children.Count }).Count } }
    }
    function Close-Shell { if ($script:shell) { [void](Wait-App $shell.TryClose()); $shell.Window.Close(); $script:shell = $null; Wait-Ui } }
    function Invoke-Entry([string]$Key, $Pick) { [void](Wait-App $shell.Do($Key, $Pick, $false)) }
    function Get-Shown { @($shell.Places.Keys | Where-Object { "$($shell.Places[$_].Visibility)" -eq 'Visible' }) -join ',' }
    function Get-Marked { @($shell.Nav.Keys | Where-Object { $shell.Nav[$_].IsChecked }) + @(if ($shell.Buttons['settings'].IsChecked) { 'Settings' }) -join ',' }
    function Get-Errors { $f = Join-Path $LogRoot 'window-errors.log'; if (Test-Path $f) { [IO.File]::ReadAllText($f); Remove-Item $f } else { '' } }
    function Set-Going([scriptblock]$Do) { $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName); try { & $Do } finally { $lock.ReleaseMutex(); $lock.Dispose() } }
    function Start-Case {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force (Join-Path $LogRoot 'state') | Out-Null
        Set-Content (Join-Path $Root 'VERSION') '1.9.0'; Set-Content (Join-Path $LogRoot 'history.csv') 'Run,Step,Status,Minutes,Note'
        $One::Exit(); $One::Forget()
        $global:Did = New-Object 'Collections.Generic.List[string]'; $global:Calls = New-Object 'Collections.Generic.List[string]'; $global:Reply = 'No'; $global:Allow = $false
        $global:Answers = [ordered]@{ 'Get-MenuSteps' = $Groups; '*Get-StepTips*' = @{ Tips = @{ 'winget apps' = '3 of 3 runs OK' }; Facts = @{ unused = '7 apps' } }; 'Receive-MenuCleanup' = @{ Total = 'It takes up 8 GB.'; Free = '6.4 GB' } }
    }
    function Stop-Case { Close-Shell; Get-Errors | Should -BeNullOrEmpty }
    $Groups = { @{ Groups = @(@{ Name = 'Updates'; About = 'Up to date.'; Steps = @(@{ Name = 'winget apps'; Help = 'Your apps' }, @{ Name = 'One, two'; Help = 'A driver of your own' }) }, @{ Name = 'Cleanup'; About = 'Space.'; Steps = @(@{ Name = 'Disk cleanup'; Help = 'Deletes' }) }); Problems = @('my-steps\x.ps1 is broken'); Disabled = @(); MinFree = 10 } }
}
AfterAll {
    $App::Start = $Saved.Start; $App::Open = $Saved.Open; [UpdateWindowsApp.MenuActions]::Run = $Saved.Run; [UpdateWindowsApp.MenuActions]::Commands = $Saved.Commands
    $Engine::Fake = $null; $Message::Answer = $null; $Ui::OffScreen = $false; [UpdateWindowsApp.HostWindow]::Quick = $false; [UpdateWindowsApp.Runs]::LockName = $RealLock; $One::Exit()
    Remove-Variable Did, Allow, Command, Calls, Answers, Reply -Scope Global -ErrorAction SilentlyContinue
    $env:LOCALAPPDATA = $SavedLocal
    Remove-TestFolder
}

Describe 'The entries of the program''s main window' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'are these, in this order' {
        # Key, page, heading, title, button, the yes of its question, what it does, options of update.ps1, a switch, opens a page or file.
        $want = @'
update|Update||Update everything|Update everything||||False
check|Update||Check what would update|Check|||-Check|False
stop|Update||||Stop the run|Stop||False
progress|Update|||||Progress||False
only|Update|||||Only||False
skip|Update|||||Skip||False
list|Update|||||List||False
pick|Update|Update more|Pick apps to update|||PickApps||False opens
extra|Update|Update more|Extra steps|||ExtraSteps||False opens
unmanaged|Update|Update more|Programs to update yourself|||Unmanaged||False opens
ownsteps|Update|Update more|Steps of your own|Open the folder||OwnSteps||False
cleanup|Clean up||Clean up now|Clean up now...|Clean up||-Only Disk cleanup|False
unused|Clean up|Find things you don't need|Unused apps|||UnusedApps||False opens
duplicates|Clean up|Find things you don't need|Duplicate files|||Duplicates||False opens
biggest|Clean up|Find things you don't need|Biggest files|||Biggest||False opens
olddrivers|Clean up|Find things you don't need|Old driver versions|||OldDrivers||False opens
startup|Clean up|Make the PC start faster|What starts with Windows|||Startup||False opens
quiet|Clean up|Make Windows quieter|Tips, suggestions and ads|||Quiet||False opens
cleanups|Clean up|Afterwards|What cleanup removed|||CleanupRecords||False opens
dashboard|Home||Home|||Dashboard||False
report|Reports||The last report|||Report||False opens
history|Reports||History|||History||False opens
month|Reports||This month|||Month||False opens
reports|Reports||All reports|||AllReports||False opens
compare|Reports|Look closer|Compare two runs|||Compare||False opens
logs|Reports|Look closer|Step logs|||Logs||False opens
support|Reports|Get help|Support bundle|Make a bundle||Support||False
clear|Reports|Clear|Clear all runs and history|Clear...|Move to the Recycle Bin|ClearHistory||False
undo|Fix and go back||Go back to an older version|||Undo||False opens
restore|Fix and go back||Restore points|||RestorePoints||False opens
reinstall|Fix and go back||Install apps from a run's lists|||Reinstall||False opens
fixupdate|Fix and go back|Repair|Windows Update|Repair...|Repair|RepairUpdate||False
fixstore|Fix and go back|Repair|Microsoft Store|Repair...|Repair|RepairStore||False
fixprint|Fix and go back|Repair|Printing|Repair...|Repair|RepairPrint||False
gaming|Fix and go back|Repair|Gaming Services|Repair...|Reinstall|RepairGaming||False
schedule|This tool|Update Windows|Scheduled runs|||Schedule||True
desktop|This tool|Update Windows|Desktop shortcut|||Desktop||True
tray|This tool|Update Windows|Tray icon at sign-in|||Tray||True
newversion|This tool|Update Windows|Check for a new version|Check|Install|NewVersion||False
whatsnew|This tool|Update Windows|What's new|||WhatsNew||False opens
doctor|This tool|Update Windows|Check this setup|Check||Doctor||False
uninstall|This tool|Remove|Remove Update Windows from this PC|Remove...|Remove|Uninstall||False
settings|Settings||||||-Settings|False opens
'@ -split "`r?`n"
        foreach ($on in $false, $true) {
            $items = $Menu::Make($on, $on, $on, 'So much.')
            $now = if ($on) { $want -replace '\|Schedule\|', '|Unschedule|' -replace '\|Desktop\|', '|NoDesktop|' -replace '\|Tray\|', '|NoTray|' } else { $want }
            @($items | ForEach-Object { "$($_.Key)|$($_.Page)|$($_.Group)|$($_.Title)|$($_.Button)|$($_.Yes)|$(if ($_.Key -ne 'settings') { $_.Action })|$(if ($_.Key -eq 'settings') { '-Settings' } else { $_.Args -join ' ' })|$($_.Switch)$(if ($_.Opens) { ' opens' })" }) | Should -Be $now
            foreach ($i in $items | Where-Object { $_.Page -notin 'Home', 'Settings' -and $_.Title }) { $i.Help | Should -Not -BeNullOrEmpty -Because $i.Key; [int]$i.Icon | Should -BeGreaterThan 0xE000 -Because $i.Key }
            ($items | Where-Object Key -eq 'cleanup').Help | Should -BeLike '*So much.*'
        }
    }
    It 'are on these pages' {
        $pages = $Menu::Pages()
        @($pages | ForEach-Object Name) | Should -Be @('Home', 'Update', 'Clean up', 'Reports', 'Fix and go back', 'This tool')
        foreach ($p in $pages | Select-Object -Skip 1) { $p.Lead | Should -Not -BeNullOrEmpty -Because $p.Name }
        $pages[5].Lead | Should -BeLike "*This is version $($App::Version())."
    }
    It 'are found by their words: "<Words>"' -ForEach @(
        @{ Words = 'driver'; Keys = 'update extra olddrivers clear' }, @{ Words = 'uninstall'; Keys = 'unused' }, @{ Words = 'xbox'; Keys = 'gaming' }, @{ Words = 'printer'; Keys = 'fixprint' }, @{ Words = 'advertising'; Keys = 'quiet' }, @{ Words = ' slow  boot '; Keys = 'startup' }
        @{ Words = 'APPS remove'; Keys = 'unused month' }, @{ Words = 'qwerty'; Keys = '' }, @{ Words = ''; Keys = '' }, @{ Words = '.*'; Keys = '' }
    ) { ($Menu::Find($Words) | ForEach-Object Key) -join ' ' | Should -BeExactly $Keys }
    It 'that open a page all have one, and only those may be asked for from outside' {
        $pages = 'settings', 'pick', 'quiet', 'extra', 'unmanaged', 'unused', 'duplicates', 'biggest', 'olddrivers', 'startup', 'reports', 'compare', 'logs', 'undo', 'restore', 'reinstall'
        @($Menu::FromOutside | Sort-Object) | Should -Be @($pages | Sort-Object)
        @([UpdateWindowsApp.MenuActions]::Pages.Keys | Sort-Object) | Should -Be @($pages | Sort-Object)
    }
}

Describe 'What the program may be asked from outside' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'is read, or refused: <Text>' -ForEach @(
        @{ Text = 'logs'; Is = 'logs||' }, @{ Text = 'settings'; Is = 'settings||' }, @{ Text = 'update-windows:dashboard'; Is = 'dashboard||' }, @{ Text = 'UPDATE-WINDOWS://Dashboard/'; Is = 'dashboard||' }
        @{ Text = 'update-windows:undo?run=2026-12-01+03%3A00&name=Name%20%26%20more'; Is = 'undo|2026-12-01 03:00|Name & more' }
        @{ Text = 'update-windows://undo/?name=git&run=2026-12-01%2003:00'; Is = 'undo|2026-12-01 03:00|git' }
        @{ Text = 'LOGS'; Is = '||' }, @{ Text = 'logs '; Is = '||' }, @{ Text = 'cleanup'; Is = '||' }, @{ Text = 'stop'; Is = '||' }, @{ Text = 'uninstall'; Is = '||' }, @{ Text = ''; Is = '||' }
        @{ Text = 'update-windows:undo?run=x&name=y'; Is = '||' }, @{ Text = 'update-windows:undo?run=2026-12-01 03:00&name='; Is = '||' }, @{ Text = 'update-windows:undo?run=2026-12-01 03:00&name=a%0Ab'; Is = '||' }
        @{ Text = 'update-windows:cleanup'; Is = '||' }, @{ Text = 'http://x'; Is = '||' }
    ) {
        $pick = $null
        $key = $Menu::Asked($Text, [ref]$pick)
        "$key|$($pick.Run)|$($pick.Name)" | Should -BeExactly $Is
    }
    It 'refuses a link with a line break at its end' { $pick = $null; $Menu::Asked("update-windows:dashboard`n", [ref]$pick) | Should -BeNullOrEmpty }
    It 'opens <Kind> <Key> for: <Typed>' -ForEach @(
        @{ Typed = ''; Kind = 'Main' }, @{ Typed = '-Menu'; Kind = 'Main' }, @{ Typed = '-window dashboard'; Kind = 'Main' }, @{ Typed = '-Window Logs'; Kind = 'Main'; Key = 'logs' }, @{ Typed = '-Window Settings'; Kind = 'Main'; Key = 'settings' }
        @{ Typed = '-Settings'; Kind = 'Settings' }, @{ Typed = '-EditSettings'; Kind = 'Settings' }, @{ Typed = '-MorningSummary'; Kind = 'Summary' }, @{ Typed = '-Window Progress'; Kind = 'Progress' }
        @{ Typed = '-Window Run -Only a,b -Check'; Kind = 'Run'; Options = '-Only a,b -Check' }, @{ Typed = '-Window Run'; Kind = 'Run' }, @{ Typed = '-Window PickApps'; Kind = 'Main'; Key = 'pick' }, @{ Typed = '-Window RepairPrint'; Kind = 'Main'; Key = 'fixprint'; Asks = $true }
        @{ Typed = '-Window Run -Apps Foo.Bar,Notepad++.Notepad++'; Kind = 'Run'; Options = '-Apps Foo.Bar,Notepad++.Notepad++' }, @{ Typed = '-Window Run -Apps'; Kind = 'Nothing' }, @{ Typed = '-Window Run -Apps Foo.Bar,-x'; Kind = 'Nothing' }, @{ Typed = '-Window Run -Apps a|b'; Kind = 'Nothing' }, @{ Typed = '-Link update-windows:pick'; Kind = 'Nothing' }
        @{ Typed = '-Window Report'; Kind = 'Do'; Key = 'report' }, @{ Typed = '-Window Nonsense'; Kind = 'Do'; Key = 'Nonsense' }
        @{ Typed = '-Window OldDrivers'; Kind = 'Main'; Key = 'olddrivers'; Asks = $true }, @{ Typed = '-Window RepairGaming'; Kind = 'Main'; Key = 'gaming'; Asks = $true }, @{ Typed = '-Window NewVersion'; Kind = 'Main'; Key = 'newversion' }
        @{ Typed = '-Window Schedule'; Kind = 'Do'; Key = 'schedule'; Asks = $true }, @{ Typed = '-Window Unschedule'; Kind = 'Do'; Key = 'schedule'; Asks = $true }, @{ Typed = '-Window OwnSteps'; Kind = 'Do'; Key = 'ownsteps'; Asks = $true }
        @{ Typed = '-Window Undo -Pick eA=='; Kind = 'Nothing' }, @{ Typed = '-Window Undo -Pick !'; Kind = 'Nothing' }, @{ Typed = '-Window Schedule -Pick Cg=='; Kind = 'Nothing' }, @{ Typed = '-Window Undo -Pick Cg=='; Kind = 'Main'; Key = 'undo' }
        @{ Typed = '-Link update-windows:dashboard'; Kind = 'Main' }, @{ Typed = '-Link update-windows:cleanup'; Kind = 'Nothing' }, @{ Typed = '-Link -Uninstall'; Kind = 'Nothing' }, @{ Typed = '-Link update-windows:dashboard -Uninstall'; Kind = 'Nothing' }
        @{ Typed = '-Window Run -Uninstall'; Kind = 'Nothing' }, @{ Typed = '-Window Logs -Only x'; Kind = 'Nothing' }, @{ Typed = '-Window'; Kind = 'Nothing' }
        @{ Typed = '-List'; Kind = '' }, @{ Typed = '-Doctor'; Kind = '' }, @{ Typed = '-Unattended'; Kind = '' }, @{ Typed = '-Uninstall -Quiet'; Kind = '' }, @{ Typed = '-Only x'; Kind = '' }
    ) {
        $w = [UpdateWindowsApp.Wish]::Of([string[]]@($Typed -split ' ' | Where-Object { $_ }))
        "$($w.Kind)|$($w.Key)|$($w.Options -join ' ')" | Should -Be "$Kind|$Key|$Options"
        if (-not $w) { return }
        # Runs, and entries that do nothing without. For an account that can't become administrator: all as the other one.
        $w.NeedsAdmin | Should -Be ($Kind -eq 'Run' -or [bool]$Asks)
        $AsAdmin::SameAccount = $Refused
        try { $w.NeedsAdmin | Should -Be ($Kind -in 'Main', 'Run', 'Do') } finally { $AsAdmin::SameAccount = $Granted }
    }
    It 'needs an administrator the first time' {
        Remove-Item (Join-Path $LogRoot 'history.csv')
        [UpdateWindowsApp.Wish]::Of([string[]]@()).NeedsAdmin | Should -BeTrue
        [UpdateWindowsApp.Wish]::Of([string[]]@('-Window', 'Logs')).NeedsAdmin | Should -BeFalse
    }
    It 'brings over what was picked when it opens again as administrator' {
        $p = [UpdateWindowsApp.MenuPick]@{ Run = '2026-12-01 03:00'; Name = "Caf$([char]0xE9) `"x`" & y"; Ticks = [string[]]@('a|1', "b`nc"); Again = $true }
        $options = $AsAdmin::Options($Menu::Item('undo'), $p, [NullString]::Value)
        ($options[0..2] -join ' ') | Should -Be '-Window Undo -Pick'
        $options[3] | Should -Match '\A[A-Za-z0-9+/=]+\z'
        $w = [UpdateWindowsApp.Wish]::Of($options)
        "$($w.Key)|$($w.Pick.Run)|$($w.Pick.Name)|$($w.Pick.Ticks -join ';')|$($w.Pick.Again)" | Should -Be "undo|$($p.Run)|$($p.Name)|a|1;b c|True"
        $AsAdmin::Options($Menu::Item('restore'), $null, '1,2,900,600') | Should -Be @('-Window', 'RestorePoints', '-Place', '1,2,900,600')
    }
    It 'opens where the window it takes over from was: <Place>' -ForEach @(
        @{ Place = '40,30,900,600'; Is = '40 30 900 600 Normal' }, @{ Place = '40,30,900,600,max'; Is = '40 30 900 600 Maximized' }
        @{ Place = '40,30,200,100'; Is = '40 30 860 560 Normal' }
        # No screen there any more, or not a place.
        @{ Place = '-30000,30,900,600'; Is = 'NaN NaN 1116 720 Normal' }, @{ Place = '40,30000,900,600,max'; Is = 'NaN NaN 1116 720 Normal' }, @{ Place = '40,30,900'; Is = 'NaN NaN 1116 720 Normal' }, @{ Place = ''; Is = 'NaN NaN 1116 720 Normal' }
    ) {
        $h = New-Object UpdateWindowsApp.HostWindow 'x', $false, 1116, 720, 860, 560
        # (Not bigger than this screen.)
        $h.Window.Width = 1116; $h.Window.Height = 720; $h.Window.MinWidth = 860; $h.Window.MinHeight = 560
        $h.PutAt($Place)
        $w = $h.Window
        "$($w.Left) $($w.Top) $($w.Width) $($w.Height) $($w.WindowState)" | Should -Be $Is
        $w.Close()
    }
    It 'tells where it is' {
        New-Shell -Open
        $shell.Window.Width = 1000; $shell.Window.Height = 650; Wait-Ui
        $shell.Place() | Should -Be '-4000,0,1000,650'
    }
}

Describe 'The main window without administrator rights' {
    BeforeEach { Start-Case; $App::Admin = $Refused }
    AfterEach { $App::Admin = $Granted; Stop-Case }
    It 'opens pages without a question' {
        New-Shell -Open
        foreach ($k in 'unused', 'undo', 'startup', 'logs', 'settings') { [void]$shell.Do($k, $null, $false); Wait-Ui { $shell.Pages.Top -and $shell.Pages.Top.Entry -eq $k } }
        $Did.Count | Should -Be 0
    }
    It 'stays as it was after a No, and is still the main one: <_>' -ForEach 'olddrivers', 'restore', 'gaming', 'uninstall' {
        New-Shell -Open
        $One::Enter(0) | Should -BeTrue
        $content = $shell.Window.Content
        Invoke-Entry $_
        $Did | Should -Be @("as administrator, a window: -Window $($Menu::Item($_).Action) -Place $($shell.Place())")
        $shell.Window.Content | Should -Be $content
        "$($shell.Window.IsEnabled) $($shell.Leaving) $($One::Mine)" | Should -Be 'True False True'
        Invoke-Click $shell.Nav['Reports']; Wait-Ui { $shell.At -eq 'Reports' }
    }
    It 'makes way for the one that is administrator after a Yes' {
        New-Shell -Open
        $One::Enter(0) | Should -BeTrue
        $global:Allow = $true
        Invoke-Entry 'olddrivers'
        Wait-Ui { $closed.IsCompleted }
        $One::Mine | Should -BeFalse
        $shell.Leaving | Should -BeTrue
    }
    It 'says so, and stays, when that one does not open' {
        New-Shell -Open
        $was = $AsAdmin::Start
        $AsAdmin::Start = { $args[2].Invoke(); throw 'no window' }
        try { Invoke-Entry 'restore' } finally { $AsAdmin::Start = $was }
        $Did[-1] | Should -BeLike "says Update Windows couldn't open as administrator: *"
        $shell.Leaving | Should -BeFalse
        Get-Errors | Should -BeLike '*As administrator*'
    }
    It 'switches the schedule in a process of its own, and stays' {
        New-Shell -Open
        $global:Allow = $true
        Invoke-Entry 'schedule'
        $Did | Should -Be @('as administrator: -Window Schedule')
        $shell.Leaving | Should -BeFalse
        # On, and another's: asks here first.
        $Did.Clear(); $global:Answers['Get-OtherTaskOwner'] = 'Anna'
        $d = New-Data; $d.Task.There = $true; $d.Task.On = $true; $shell.Show($d)
        Invoke-Entry 'schedule'
        $Did[0] | Should -BeLike 'asks Switch the scheduled runs off?*Anna set them up*'; $Did.Count | Should -Be 1
        $global:Reply = 'Yes'; $shell.Show($d)
        Invoke-Entry 'schedule'
        $Did[-1] | Should -Be 'as administrator: -Window Unschedule'
    }
    It 'makes the folder for your own steps as administrator, and only opens one that is there' {
        New-Shell -Open
        Invoke-Entry 'ownsteps'
        $global:Answers['*$OwnStepsName*'] = 'C:\x\my-steps'
        Invoke-Entry 'ownsteps'
        $Did | Should -Be @('as administrator: -Window OwnSteps', 'open C:\x\my-steps')
    }
    It 'marks what Windows asks about with a shield, and nothing once it is administrator' {
        $marked = { @($shell.Buttons.Keys | Where-Object { $shell.Buttons[$_].Content -is [Windows.Controls.Panel] -and [Windows.Automation.AutomationProperties]::GetHelpText($shell.Buttons[$_]) -like "*$($Ui::ShieldHelp)*" } | Sort-Object) -join ' ' }
        New-Shell -Open
        & $marked | Should -Be 'check cleanup fixprint fixstore fixupdate gaming olddrivers only ownsteps restore skip uninstall update'
        $Automation::GetName($shell.Buttons['gaming']) | Should -Be 'Repair...: Gaming Services'
        $shell.Facts['cleanup'].Text | Should -Be 'Frees at least 6.4 GB'
        Close-Shell
        $App::Admin = $Granted
        New-Shell -Open
        & $marked | Should -BeNullOrEmpty
    }
}

Describe 'The program''s main window' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'has only Home before it is drawn, then the rest' {
        New-Shell
        @($shell.Places.Keys | Where-Object { $shell.Places[$_].Children.Count }) | Should -Be 'Home'
        $Calls.Count | Should -Be 0
        $script:closed = $shell.Open($null)
        Wait-Ui { $shell.Steps.Count -eq 3 -and $shell.Buttons.ContainsKey('uninstall') -and $shell.Buttons.ContainsKey('report') -and $shell.Buttons.ContainsKey('gaming') -and "$($shell.Facts['cleanup'].Text)" -like 'Frees*' }
        foreach ($i in $Menu::Items) { if ($i.Icon -ne [char]0) { $shell.Buttons.ContainsKey($i.Key) | Should -BeTrue -Because $i.Key; $shell.Helps[$i.Key].Text | Should -Not -BeNullOrEmpty } }
        $shell.Facts['cleanup'].Text | Should -Be 'Frees about 6.4 GB'
        $shell.Helps['cleanup'].Text | Should -BeLike '*how old. It takes up 8 GB.'
        $shell.Facts['unused'].Text | Should -Be '7 apps'
        $shell.Steps[0].Box.ToolTip | Should -Be '3 of 3 runs OK'
        $shell.Steps[2].Box.ToolTip | Should -Be 'Not run yet.'
        Get-TestTexts $shell.Places['Update'] | Should -Contain 'my-steps\x.ps1 is broken'
    }
    It 'shows the page clicked, marked at the left' {
        New-Shell -Open
        foreach ($p in 'Clean up', 'This tool', 'Home') { Invoke-Click $shell.Nav[$p]; Wait-Ui { $shell.At -eq $p }; Get-Shown | Should -Be $p; Get-Marked | Should -Be $p }
        $shell.Nav['Reports'].IsChecked = $true   # as a screen reader does
        Wait-Ui { $shell.At -eq 'Reports' }
        Get-Shown | Should -Be 'Reports'
    }
    It 'says how the last run went, with what needs a look, failures first and five of many' {
        $d = New-Data
        $d.Problems.Add((New-Problem 'winget apps' 'FAILED (exit code 1)' 'no internet')); 1..6 | ForEach-Object { $d.Problems.Add((New-Problem "Step $_" 'OK (warnings)' "note $_")) }
        $d.Advice['Step 1'] = 'Do this.'
        New-Shell -Data $d
        $texts = @(Get-TestTexts $shell.Places['Home'])
        foreach ($t in '1 step failed, 6 things need a look', "winget apps: didn't finish", 'No internet. The next run tries it again. If it keeps failing, its log says why.', 'Do this.', 'Note 4') { $texts | Should -Contain $t }
        $texts | Should -Not -Contain 'Note 5'
        $shell.Home.LastRun.Text | Should -BeLike 'Last run yesterday at *. 41 steps, 1 app updated.'
        $all = @($shell.Home.Body.Children | Where-Object { "$($_.Content)" -eq 'Show all 7' })[0]
        Invoke-Click $all; Wait-Ui
        Get-TestTexts $shell.Places['Home'] | Should -Contain 'Note 6'
    }
    It 'makes Home anew only when it says something else' {
        New-Shell
        $first = $shell.Home.Body.Children[0]
        $shell.Show((New-Data)); $shell.Home.Body.Children[0] | Should -Be $first
        $shell.Show((New-Data @{ LastRun = '2026-01-01 03:00' })); $shell.Home.Body.Children[0] | Should -Not -Be $first
        $shell.Home.Headline.Text | Should -Be 'No run in the last 30 days'
    }
    It 'says that this version is new until that is hidden' {
        New-Shell -Data (New-Data @{ Notice = [UpdateWindowsApp.Notice]@{ Kind = 'updated'; Title = 'New'; Help = 'x' } })
        $shell.Home.NoticePlace.Children.Count | Should -Be 1
        Get-TestTexts $shell.Home.NoticePlace | Should -Contain 'New'
        $hide = $shell.Home.NoticePlace.Children[0].Child
        $find = { param($e) foreach ($c in [Windows.LogicalTreeHelper]::GetChildren($e)) { if ($c -is [Windows.Controls.Button] -and "$($c.Content)" -eq 'Hide') { $c } elseif ($c -is [Windows.DependencyObject]) { & $find $c } } }
        Invoke-Click @(& $find $shell.Home.NoticePlace.Children[0])[0]
        Wait-Ui { $shell.Home.NoticePlace.Children.Count -eq 0 }
        Get-Content (Join-Path $LogRoot 'state\seen-version.txt') | Should -Be '1.9.0'
    }
    It 'says how far a run is, and starts no other' {
        New-Shell -Open
        $d = New-Data @{ Running = $true; Progress = [UpdateWindowsApp.RunProgress]@{ Step = 'winget apps'; Number = 5; Total = 26; StepStarted = Get-Date } }
        $shell.Show($d)
        $shell.Home.Headline.Text | Should -Be 'Running: winget apps'
        "$($shell.Home.Actions.Visibility)" | Should -Be 'Collapsed'
        foreach ($c in $shell.RunCards) { "$($c.Root.Visibility) $($c.Progress.Value)/$($c.Progress.Maximum) $($c.Note.Text)" | Should -Be 'Visible 5/26 This step: your apps. You can use the PC meanwhile. Show the run says more.' }
        $shell.RunCards.Count | Should -Be 2
        @($shell.Runners | Where-Object IsEnabled).Count | Should -Be 0
        $shell.Show((New-Data))
        @($shell.Runners | Where-Object { -not $_.IsEnabled }).Count | Should -Be 0
    }
    It 'puts its search above the page and the names under the icons when it is narrow' {
        New-Shell -Open
        $shell.Compact | Should -BeFalse
        $shell.Window.Width = 860; Wait-Ui { $shell.Compact }
        $shell.Search.IsVisible | Should -BeTrue
        $shell.Nav['Home'].Content.Orientation | Should -Be 'Vertical'
        $shell.Window.Width = 1100; Wait-Ui { -not $shell.Compact }
        $shell.Search.IsVisible | Should -BeTrue
    }
    It 'counts the steps ticked in a bar on their page only, and runs those or all but those' {
        New-Shell -Open
        [void](Wait-App $shell.GoTo('Update'))
        "$($shell.TickBar.Visibility)" | Should -Be 'Collapsed'
        Invoke-Entry 'only'; Invoke-Entry 'skip'
        $shell.Steps[0].Box.IsChecked = $true; $shell.Steps[1].Box.IsChecked = $true
        "$($shell.TickBar.Visibility) $($shell.Ticked.Text)" | Should -Be 'Visible 2 steps ticked'
        Invoke-Entry 'only'; Invoke-Entry 'skip'
        $Did | Should -Be @('says Tick the steps to run first. They are on the Update page, under Choose steps.', 'says Tick the steps to leave out first. They are on the Update page, under Choose steps.', 'start -Window Run -Only "winget apps,One? two"', 'start -Window Run -Skip "winget apps,One? two"')
        [void](Wait-App $shell.GoTo('Home'))
        "$($shell.TickBar.Visibility)" | Should -Be 'Collapsed'
    }
    It 'lists steps that changed anew, and keeps the ticks' {
        New-Shell -Open
        $shell.Steps[2].Box.IsChecked = $true
        $global:Answers['Get-MenuSteps'] = @{ Groups = @(@{ Name = 'Cleanup'; About = 'x'; Steps = @(@{ Name = 'New one'; Help = 'h' }, @{ Name = 'Disk cleanup'; Help = 'h' }) }); Problems = @(); Disabled = @(); MinFree = 10 }
        New-Item -ItemType Directory (Join-Path $Root 'my-steps') | Out-Null; Set-Content (Join-Path $Root 'my-steps\1.ps1') 'x'
        [void](Wait-App $shell.Refresh($false))
        Wait-Ui { $shell.Steps.Count -eq 2 }
        $shell.Ticks() -join ',' | Should -Be 'Disk cleanup'
    }
    It 'says so when the steps cannot be looked up, and does not ask again and again' {
        $global:Answers['Get-MenuSteps'] = { New-Object UpdateWindowsApp.EngineException 'lib is gone', $null }
        $script:shell = New-Object UpdateWindowsApp.Shell (New-Reader), $false
        $shell.Prepare((New-Data), 'Update', $null)
        $script:closed = $shell.Open($null)
        Wait-Ui { Test-Path (Join-Path $LogRoot 'window-errors.log') }
        Wait-Ui
        [void](Wait-App $shell.Refresh($true)); Wait-Ui
        @($global:Calls -like 'Get-MenuSteps*').Count | Should -Be 1
        Get-Errors | Should -BeLike '*lib is gone*'
    }
    It 'looks nothing up again while nothing changes' {
        New-Shell -Open
        [void](Wait-App $shell.Refresh($false)); Wait-Ui { $shell.Steps.Count }; Wait-Ui
        $n = $Calls.Count
        foreach ($i in 1..5) { [void](Wait-App $shell.Refresh($false)); Wait-Ui }
        $Calls.Count | Should -Be $n
    }
}

Describe 'The program''s search' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'shows what fits, steps too, and the page again when it is cleared' {
        New-Shell -Open
        $shell.Search.Text = 'driver'; Wait-Ui { "$($shell.Found.Visibility)" -eq 'Visible' }
        Get-Shown | Should -Be ''; Get-Marked | Should -Be ''
        $keys = @($shell.Found.Children | Where-Object { $_.Tag } | ForEach-Object Tag)
        $keys | Should -Be (@($Menu::Find('driver') | ForEach-Object Key) + 'One, two' + 'settings')
        $shell.Search.Text = 'qwerty'; Wait-Ui { @(Get-TestTexts $shell.Found) -contains 'Nothing found' }
        $shell.Search.Text = ''; Wait-Ui { "$($shell.Found.Visibility)" -eq 'Collapsed' }
        Get-Shown | Should -Be 'Home'; Get-Marked | Should -Be 'Home'
    }
    It 'opens a page found, but only shows where something to start is' {
        New-Shell -Open
        $shell.Search.Text = 'biggest files'; Wait-Ui { $shell.Found.Children.Count }
        [void](Send-Key $shell.Window 'Escape'); Wait-Ui
        $shell.Search.Text | Should -Be ''
        $shell.Search.Text = 'gaming services'; Wait-Ui { @($shell.Found.Children | Where-Object { $_.Tag -eq 'gaming' }).Count }
        $b = @($shell.Found.Children | Where-Object { $_.Tag -eq 'gaming' })[0]; Invoke-Click $b
        Wait-Ui { $shell.At -eq 'Fix and go back' }; Wait-Ui
        $Did.Count | Should -Be 0
        $shell.Search.Text = 'biggest'; Wait-Ui { @($shell.Found.Children | Where-Object { $_.Tag -eq 'biggest' }).Count }
        Invoke-Click @($shell.Found.Children | Where-Object { $_.Tag -eq 'biggest' })[0]
        Wait-Ui { $shell.Pages.Top }
        $shell.Pages.Top.Title | Should -Be 'Biggest files'
    }
}

Describe 'Pages over the program''s own' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'open from a card, and go back to it' {
        New-Shell -Open
        [void](Wait-App $shell.GoTo('Clean up'))
        Invoke-Click $shell.Buttons['unused']; Wait-Ui { $shell.Pages.Top }
        "$($shell.ViewPlace.Visibility) $($shell.Scroll.Visibility) $($shell.Back.Visibility)" | Should -Be 'Visible Collapsed Visible'
        $Automation::GetName($shell.Back) | Should -Be 'Back to Clean up'
        $shell.Pages.Top.Entry | Should -Be 'unused'
        Send-Key $shell.Window 'Escape' | Should -BeTrue
        Wait-Ui { -not $shell.Pages.Top -and -not $shell.Opening }
        Get-Shown | Should -Be 'Clean up'
        [Windows.Input.FocusManager]::GetFocusedElement($shell.Window) | Should -Be $shell.Buttons['unused']
    }
    It 'give way to another entry, once, and stay for their own' {
        New-Shell -Open
        $shell.Invoke('logs'); Wait-Ui { $shell.Pages.Top }
        $logs = $shell.Pages.Top
        $shell.Invoke('logs'); Wait-Ui; $shell.Pages.Top | Should -Be $logs
        $shell.Invoke('undo'); Wait-Ui { $shell.Pages.Top.Entry -eq 'undo' }
        $shell.Pages.Count | Should -Be 1
        [void]$shell.OpenLog('Backups'); Wait-Ui { $shell.Pages.Top.Entry -eq 'logs' }
        $shell.Pages.Top.Text.Text | Should -Be '||Backups'
        $shell.Invoke('dashboard'); Wait-Ui { -not $shell.Pages.Top -and $shell.At -eq 'Home' }
    }
    It 'mark the settings at the left, without a way back of their own' {
        New-Shell -Open
        Invoke-Click $shell.Buttons['settings']; Wait-Ui { $shell.Pages.Top }
        Get-Marked | Should -Be 'Settings'; "$($shell.Back.Visibility)" | Should -Be 'Collapsed'
        Invoke-Click $shell.Nav['Reports']; Wait-Ui { -not $shell.Pages.Top -and $shell.At -eq 'Reports' }
        Get-Marked | Should -Be 'Reports'
    }
    It 'do not open over where you have gone since' {
        New-Shell -Open
        $key = @($Pages.Keys | Where-Object { $_ -ne 'settings' })[0]; $was = $Pages[$key]
        $later = New-Object 'Threading.Tasks.TaskCompletionSource[UpdateWindowsApp.Page]'
        $Pages[$key] = { $later.Task }.GetNewClosure()
        try {
            $doing = $shell.Do($key, $null, $false)
            Wait-Ui
            Invoke-Click $shell.Nav['Clean up']
            Wait-Ui { $shell.At -eq 'Clean up' }
            $later.SetResult((New-Object UpdateWindowsApp.TextPage 'Late'))
            [void](Wait-App $doing)
            $shell.Pages.Top | Should -BeNullOrEmpty
            $shell.At | Should -Be 'Clean up'
        } finally { $Pages[$key] = $was }
    }
    It 'say why when there is nothing to open' {
        $was = [UpdateWindowsApp.MenuActions]::Pages['compare']
        [UpdateWindowsApp.MenuActions]::Pages['compare'] = { param($p) $p.Message = 'Only one run.'; [Threading.Tasks.Task]::FromResult([UpdateWindowsApp.Page]$null) }
        try { New-Shell -Open -At 'compare'; Wait-Ui { $Did.Count } } finally { [UpdateWindowsApp.MenuActions]::Pages['compare'] = $was }
        $Did | Should -Be @('says Only one run.')
        Wait-Ui { "$($shell.Scroll.Visibility)" -eq 'Visible' }
        "$(Get-Shown) $($shell.Wait.Visibility)" | Should -Be 'Reports Collapsed'
    }
    It 'open at once when the window was opened for one, on the entry''s page' {
        New-Shell -At 'undo' -Pick ([UpdateWindowsApp.MenuPick]@{ Run = '2026-12-01 03:00'; Name = 'git' })
        "$($shell.Wait.Visibility) $($shell.Scroll.Visibility)" | Should -Be 'Visible Collapsed'
        Get-TestTexts $shell.Wait | Should -Contain 'Opening...'
        $script:closed = $shell.Open($null); Wait-Ui { $shell.Pages.Top }
        $shell.Pages.Top.Text.Text | Should -Be '2026-12-01 03:00|git|'
        $Automation::GetName($shell.Back) | Should -Be 'Back to Fix and go back'
        $shell.GoBack(); Wait-Ui { -not $shell.Pages.Top }
        Get-Shown | Should -Be 'Fix and go back'
    }
    It 'show Home once its data comes later than the window' {
        New-Shell -Data $null
        "$($shell.Wait.Visibility)" | Should -Be 'Visible'
        $script:closed = $shell.Open($null); $shell.Came((New-Data)); Wait-Ui
        "$($shell.Wait.Visibility) $($shell.Scroll.Visibility)" | Should -Be 'Collapsed Visible'
        $shell.Home.Headline.Text | Should -Not -BeNullOrEmpty
    }
    It 'wait for the end of a change before the window closes' {
        New-Shell -Open
        $done = New-Object 'Threading.Tasks.TaskCompletionSource[bool]'
        $shell.Actions.GetType().GetProperty('Must').SetValue($shell.Actions, $done.Task)
        $closing = $shell.TryClose(); Wait-Ui
        $shell.Leaving | Should -BeFalse
        $done.SetResult($true)
        Wait-App $closing | Should -BeTrue
        Wait-Ui { $closed.IsCompleted }
    }
}

Describe 'What the program''s entries do' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'starts a run in a window of its own: <Key>' -ForEach @(@{ Key = 'update'; Line = 'start -Window Run' }, @{ Key = 'check'; Line = 'start -Window Run -Check' }) { New-Shell -Open; Invoke-Entry $Key; $Did | Should -Be @($Line) }
    It 'asks before it <Key>s, and does it only after a yes' -ForEach @(
        @{ Key = 'cleanup'; Question = 'Clean up now?'; Then = 'start -Window Run -Only "Disk cleanup"' }
        @{ Key = 'clear'; Question = "Move every run's report and logs, the history and its charts (5 MB) to the Recycle Bin?"; Then = 'says All runs and the history are in the Recycle Bin; restore them from there if you need them.' }
        @{ Key = 'gaming'; Question = "Reinstall Gaming Services?"; Then = '' }
        @{ Key = 'uninstall'; Question = 'This removes what Update Windows set up on this PC:'; Then = "says Removed. To finish, delete its folder: *" }
    ) {
        $global:Answers['*Get-CleanupQuestion*'] = "Clean up now?`n`nThis deletes"; $global:Answers['*Get-RunDataSize*'] = '5 MB'; $global:Answers['*Clear-RunData*'] = 0
        $global:Answers['*Get-AppxPackage*'] = $true; $global:Answers['Get-GamingServicesRepairCommand'] = 'repair it'; $global:Answers['Get-UninstallItems'] = @{ Label = 'The schedule' }
        New-Shell -Open
        $before = $Calls.Count
        Invoke-Entry $Key
        $Did.Count | Should -Be 1; $Did[0] | Should -BeLike "asks $($Question.Replace('[', '?'))*"
        @($Calls | Select-Object -Skip $before | Where-Object { $_ -match 'Clear-RunData|Remove-Uninstall|New-Safety|RepairCommand' }).Count | Should -Be 0
        $global:Reply = 'Yes'; $Did.Clear()
        Invoke-Entry $Key
        if ($Then) { $Did[1] | Should -BeLike $Then } else { $global:Command | Should -BeLike 'Repairing Gaming Services|repair it|*|False'; @($Calls | Where-Object { $_ -like 'New-SafetyRestorePoint*' }).Count | Should -Be 1 }
    }
    It 'repairs <Key> only after a yes, in a page of its own' -ForEach @(
        @{ Key = 'fixupdate'; What = 'update'; Title = 'Repair Windows Update'; Question = 'asks Repair Windows Update?*update history*' }
        @{ Key = 'fixstore'; What = 'store'; Title = 'Repair the Microsoft Store'; Question = 'asks Repair the Microsoft Store?*' }
        @{ Key = 'fixprint'; What = 'print'; Title = 'Repair printing'; Question = 'asks Repair printing?*thrown away*' }
    ) {
        $global:Command = $null; $global:Answers['Get-RepairCommand'] = 'mend it'; $global:Answers['Test-RestartPending'] = $false; $global:Answers['Test-OtherAccount'] = $false
        New-Shell -Open
        Invoke-Entry $Key
        $Did.Count | Should -Be 1; $Did[0] | Should -BeLike $Question
        $global:Command | Should -BeNullOrEmpty
        $global:Reply = 'Yes'
        Invoke-Entry $Key
        $global:Command | Should -BeLike "$Title|mend it|*|False"
        @($Calls | Where-Object { $_ -like "Get-RepairCommand*$What*" }).Count | Should -Be 1
    }
    It 'repairs nothing during a run, while a restart is waiting, or for another account' {
        $global:Command = $null; $global:Reply = 'Yes'; $global:Answers['Get-RepairCommand'] = 'mend it'; $global:Answers['Test-RestartPending'] = $true; $global:Answers['Test-OtherAccount'] = $true
        New-Shell -Open
        Set-Going { Invoke-Entry 'fixprint' }
        Invoke-Entry 'fixupdate'; Invoke-Entry 'fixstore'
        $Did[0] | Should -Be 'says A run is going on. Repair this once it has finished.'
        $Did[1] | Should -BeLike 'says Windows is waiting for a restart*'
        $Did[2] | Should -BeLike "says You opened this with another account's password*"
        $global:Command | Should -BeNullOrEmpty
    }
    It 'does not clear or remove during a run, and stops only a run going on' {
        New-Shell -Open
        Invoke-Entry 'stop'
        Set-Going { Invoke-Entry 'clear'; Invoke-Entry 'uninstall'; Invoke-Entry 'stop' }
        $Did[0] | Should -Be 'says No run is going on.'
        $Did[1] | Should -Be 'says A run is going on. Clear the runs once it has finished.'
        $Did[2] | Should -Be 'says A run is going on. Remove it once the run has finished.'
        $Did[3] | Should -BeLike 'asks Stop the run?*'
        Test-Path (Join-Path $LogRoot 'state\stop-requested') | Should -BeFalse
        $global:Reply = 'Yes'
        Set-Going { Invoke-Entry 'stop'; Invoke-Entry 'progress' }
        Test-Path (Join-Path $LogRoot 'state\stop-requested') | Should -BeTrue
        $Did[-1] | Should -Be 'start -Window Progress'
    }
    It 'opens the pages of the runs, or says there are none' {
        New-Shell -Open
        foreach ($k in 'report', 'history', 'month', 'cleanups', 'support') { Invoke-Entry $k }
        @($Did | Where-Object { $_ -notlike 'says *' }).Count | Should -Be 0; $Did.Count | Should -Be 5; $Did.Clear()
        foreach ($f in 'Report\2026-12\a.html', 'History.html', 'Monthly\2026-11.html', 'Monthly\2026-12.html') { New-Item -ItemType File -Force (Join-Path $LogRoot $f) | Out-Null }
        $global:Answers['*Get-CleanupRecords*'] = 'C:\a b.txt'; $global:Answers['*Export-SupportBundle*'] = 'C:\s.zip'
        foreach ($k in 'report', 'history', 'month', 'cleanups', 'support') { Invoke-Entry $k }
        $Did | Should -Be @("open $LogRoot\Report\2026-12\a.html", "open $LogRoot\History.html", "open $LogRoot\Monthly\2026-12.html", 'run notepad.exe "C:\a b.txt"', 'run explorer.exe /select,"C:\s.zip"')
    }
    It 'shows the steps and the check in a window, and what is new in the browser' {
        New-Shell -Open
        Invoke-Entry 'list'; $global:Command | Should -Be "The steps|& '$Root\update.ps1' -List|Looking at which steps would run on this PC. This takes a few seconds.|Every step, and whether it would run on this PC.|True"
        Invoke-Entry 'doctor'; $global:Command | Should -BeLike "Check this setup|*-Doctor|*|True"
        Invoke-Entry 'whatsnew'; $Did | Should -Be @("open $ReleasePage")
        Get-Content (Join-Path $LogRoot 'state\seen-version.txt') | Should -Be '1.9.0'
    }
    It 'switches where it was clicked to, waits for the work, and says what went wrong' {
        New-Shell -Open
        $b = $shell.Buttons['desktop']
        $b.IsChecked = $true; Wait-Ui { -not $shell.Opening }
        @($Calls | Where-Object { $_ -like '*Set-Shortcut*Desktop*' }).Count | Should -Be 1
        $b.IsChecked | Should -BeFalse   # it isn't there after all
        Set-Content (Join-Path $Root 'a.lnk') 'x'; [void](Wait-App $shell.Refresh($false))
        $b.IsChecked | Should -BeTrue; $b.ToolTip | Should -BeLike 'Remove the desktop shortcut.*'
        @($Calls | Where-Object { $_ -like '*Set-Shortcut*' }).Count | Should -Be 1   # showing it is no click
        $global:Answers['Set-Shortcut'] = { throw 'no access' }
        $b.IsChecked = $false; Wait-Ui { $Did.Count -and -not $shell.Opening }
        $Did[0] | Should -BeLike "says That didn't work: *no access*Try it once more.*"
        $b.IsChecked | Should -BeTrue
        Get-Errors | Should -BeLike '*no access*'
    }
    It 'switches the schedule on, or says why not, and asks before switching off another''s' {
        New-Shell -Open
        $global:Answers['*Register-UpdateTask*'] = "You opened this with another account's password"
        Invoke-Entry 'schedule'
        $Did | Should -Be @("says You opened this with another account's password"); $Did.Clear()
        $d = New-Data; $d.Task.There = $true; $d.Task.On = $true; $shell.Show($d)
        $global:Answers['Get-OtherTaskOwner'] = 'Anna'
        Invoke-Entry 'schedule'
        $Did[0] | Should -BeLike "asks Switch the scheduled runs off?`n`nAnna set them up*"
        @($Calls | Where-Object { $_ -eq 'Unregister-UpdateTask' }).Count | Should -Be 0
        $shell.Show($d); $global:Reply = 'Yes'
        Invoke-Entry 'schedule'
        @($Calls | Where-Object { $_ -eq 'Unregister-UpdateTask' }).Count | Should -Be 1
    }
    It 'a new version: <Case>' -ForEach @(
        @{ Case = 'none'; Version = '1.9.0'; Says = 'says You have the newest version (1.9.0).' }
        @{ Case = 'offline'; Version = $null; Says = "says Couldn't reach GitHub*" }
        @{ Case = 'for a git copy'; Version = '1.10.0'; Git = $true; Says = 'says Version 1.10.0 is out; you have 1.9.0. This copy*git pull*' }
        @{ Case = 'without its installer yet'; Version = '1.10.0'; Url = ''; Says = "says *Its installer can't be downloaded yet*" }
        @{ Case = 'after a no'; Version = '1.10.0'; Says = "asks Version 1.10.0 is out; you have 1.9.0.`n`nWhat's new:`n- One`n- Two`n`nInstall it now?*" }
        @{ Case = 'after a yes'; Version = '1.10.0'; Yes = $true; Says = 'asks *'; Installs = 1 }
        @{ Case = 'that cannot be saved'; Version = '1.10.0'; Yes = $true; Bad = $true; Says = 'says Version 1.10.0 was not installed: *checksum differs*' }
    ) {
        if (-not $Git) { Set-Content (Join-Path $Root 'installed.txt') 'x' }
        $release = [pscustomobject]@{ Version = $Version; Url = $(if ($null -eq $Url) { 'https://x' } else { $Url }); News = @('One', 'Two') }
        $global:Answers['Get-LatestRelease'] = if ($Version) { $release } else { { throw 'offline' } }
        if ($Bad) { $global:Answers['*Save-Release*'] = { throw 'checksum differs' } }
        if ($Yes) { $global:Reply = 'Yes' }
        New-Shell -Open
        Invoke-Entry 'newversion'
        $Did[-1] | Should -BeLike $Says
        @($Calls | Where-Object { $_ -like 'Install-WaitingUpdate*' }).Count | Should -Be ([int]$Installs)
        $shell.Leaving | Should -Be ([bool]$Installs)
    }
    It 'asks nothing without its window: only what needs no answer is done' {
        $do = { param($key) Wait-App ([Activator]::CreateInstance([UpdateWindowsApp.MenuActions], [object[]]@(, $null))).Do($Menu::Item($key), (New-Object 'Collections.Generic.List[string]'), $null, $true) }
        $global:Answers['*Get-RunDataSize*'] = '5 MB'; $global:Reply = 'Yes'
        & $do 'report' | Should -BeLike 'No reports yet*'
        & $do 'clear' | Should -BeNullOrEmpty
        @($Did).Count | Should -Be 0; @($Calls | Where-Object { $_ -like '*Clear-RunData*' }).Count | Should -Be 0
    }
}

Describe 'Only one main window of the program' {
    BeforeEach { Start-Case }
    AfterEach { Stop-Case }
    It 'lets only administrators and you signal it' {
        $signal = $One::NewSignal("Local\UpdateWindowsTest-$PID", 'AutoReset')
        try {
            $rules = @($signal.GetAccessControl().GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]))
            @($rules | ForEach-Object { "$($_.IdentityReference)" } | Sort-Object) | Should -Be @(@('S-1-5-32-544', "$([Security.Principal.WindowsIdentity]::GetCurrent().User)") | Sort-Object)
            foreach ($r in $rules) { "$($r.EventWaitHandleRights) $($r.AccessControlType)" | Should -Be 'Modify, ReadPermissions, Synchronize Allow' }
        } finally { $signal.Dispose() }
    }
    It 'can take over the signal of the window before it, which is still there' {
        # (That one goes once this one is on the screen.)
        $name = "Local\UpdateWindowsTest-$PID"
        $before = $One::NewSignal($name, 'AutoReset')
        try {
            $next = $One::NewSignal($name, 'AutoReset')
            $before.Dispose()
            $asked = [Threading.EventWaitHandle]::OpenExisting($name, [Security.AccessControl.EventWaitHandleRights]'Modify, Synchronize')
            try { [void]$asked.Set(); $next.WaitOne(1000) | Should -BeTrue } finally { $asked.Dispose(); $next.Dispose() }
        } finally { $before.Dispose() }
    }
    It 'stays the same window when the version changes under it' {
        $was = $One::Name('Main')
        Set-Content (Join-Path $Root 'VERSION') '2.0.0'; $One::Name('Main') | Should -Be $was
        $One::Forget(); $One::Name('Main') | Should -Not -Be $was
    }
    It 'takes what the launcher asks, and shows it' {
        New-Shell -Open
        $One::Enter(0) | Should -BeTrue
        $One::Listen($shell)
        $ask = {
            param($Line)
            $a = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetType('UpdateWindowsApp.OneWindow') } | Select-Object -Last 1
            $r = $a.GetType('Request').GetMethod('For').Invoke($null, @(, [string[]]$Line))
            $r.GetType().GetMethod('Give', [type[]]@([int])).Invoke($r, @(6000))
        }
        $ps = [powershell]::Create(); [void]$ps.AddScript($ask.ToString()).AddArgument(@('-Window', 'Biggest'))
        $work = $ps.BeginInvoke()
        Wait-Ui { $shell.Pages.Top }
        Wait-Ui { $work.IsCompleted }
        $ps.EndInvoke($work) | Should -Be $true
        $ps.Dispose()
        "$($shell.Pages.Top.Entry) $($shell.At)" | Should -Be 'biggest Clean up'
        Get-ChildItem (Join-Path $LogRoot 'state') -Filter 'open-*' | Should -BeNullOrEmpty
    }
    It 'shows nothing for <Why>, and takes the request away' -ForEach @(
        @{ Why = 'what it does not know'; Text = 'cleanup' }, @{ Why = 'one left from before'; Text = 'logs'; Old = $true }, @{ Why = 'a text too long'; Text = 'x' * 5000 }) {
        New-Shell -Open
        $f = Join-Path $LogRoot 'state\open-1.txt'
        [IO.File]::WriteAllText($f, $Text); if ($Old) { (Get-Item $f).LastWriteTime = (Get-Date).AddMinutes(-5) }
        $One::Receive($shell); Wait-Ui
        $shell.Pages.Top | Should -BeNullOrEmpty; $Did.Count | Should -Be 0
        Test-Path $f | Should -BeFalse
    }
    It 'opens the last of several' {
        New-Shell -Open
        $f = Join-Path $LogRoot 'state\open-1.txt'; [IO.File]::WriteAllText($f, 'logs'); (Get-Item $f).LastWriteTime = (Get-Date).AddSeconds(-5)
        [IO.File]::WriteAllText((Join-Path $LogRoot 'state\open-2.txt'), (Get-UndoLink '2026-12-01 03:00' 'git'))
        $One::Receive($shell); Wait-Ui { $shell.Pages.Top }
        $shell.Pages.Top.Text.Text | Should -Be '2026-12-01 03:00|git|'
    }
}
