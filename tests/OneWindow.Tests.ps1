# One main window: opening it at one of its tools, and handing that over to the one that is open already.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    # The main window of another program: a thread that has the mutex, and with $Takes the event too, takes requests.
    function Start-OtherWindow([switch]$Takes) {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($Main, $Open, $State, $Takes, $Shared)
            $mutex = New-Object Threading.Mutex $false, $Main
            $signal = New-Object Threading.EventWaitHandle $false, 'AutoReset', $Open
            [void]$mutex.WaitOne(); $Shared.Ready = $true
            while (-not $Shared.Stop) {
                if ($signal.WaitOne(20) -and $Takes) { foreach ($f in [IO.Directory]::GetFiles($State, 'open-*.txt')) { $Shared.Got = [IO.File]::ReadAllText($f); [IO.File]::Delete($f) } }
            }
            $mutex.ReleaseMutex(); $mutex.Dispose(); $signal.Dispose()
        }.ToString())
        $shared = [hashtable]::Synchronized(@{})
        foreach ($x in (Get-MainWindowName 'Main'), (Get-MainWindowName 'Open'), (Join-Path $Run.LogRoot 'state'), [bool]$Takes, $shared) { [void]$ps.AddArgument($x) }
        $work = $ps.BeginInvoke()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not $shared.Ready -and $clock.Elapsed.TotalSeconds -lt 20) { Start-Sleep -Milliseconds 20 }
        @{ Shell = $ps; Work = $work; Shared = $shared }
    }
    function Stop-OtherWindow($Other) { $Other.Shared.Stop = $true; [void]$Other.Shell.EndInvoke($Other.Work); $Other.Shell.Dispose() }
}
AfterAll { Exit-MainWindow; Remove-TestFolder }

Describe 'What another start may ask for' {
    It 'is only entries that show a page' {
        $items = @(Get-MenuItems $false)
        foreach ($key in $MenuPageKeys) {
            $item = @($items | Where-Object { $_.Key -eq $key })
            $item.Count | Should -Be 1 -Because $key
            if ($key -eq 'settings') { continue }   # its Args only open it on its own; there, Save is a click of yours
            foreach ($no in 'Args', 'Yes', 'Switch', 'Button') { $item[0].ContainsKey($no) | Should -BeFalse -Because "$key does more than showing a page ($no)" }
            (ConvertFrom-MenuRequest $key).Key | Should -Be $key
        }
    }
    It 'is nothing else: <Text>' -ForEach @(@('update', 'cleanup', 'stop', 'schedule', 'uninstall', 'clear', 'doctor', 'list', 'LOGS', 'logs ', '', 'update-windows:undo?run=x&name=y', ('x' * 3000)) | ForEach-Object { @{ Text = $_ } }) {
        ConvertFrom-MenuRequest $Text | Should -BeNullOrEmpty
    }
    It 'can be a report''s Go back link, or Home' {
        $what = ConvertFrom-MenuRequest (Get-UndoLink '2026-12-01 03:00' 'Name & more')
        $what.Key | Should -Be 'undo'; $what.Pick.Run | Should -Be '2026-12-01 03:00'; $what.Pick.Name | Should -Be 'Name & more'
        (ConvertFrom-MenuRequest 'update-windows:dashboard').Key | Should -Be 'dashboard'
    }
    It 'is asked for by Update Windows.exe in the same words' {
        $code = [IO.File]::ReadAllText((Join-Path $RepoRoot 'launcher\Launcher.cs'))
        $list = [regex]::Match($code, '(?s)Pages = \{(.+?)\};').Groups[1].Value
        $pairs = @([regex]::Matches($list, '\{ "(\w+)", "(\w*)" \}'))
        $items = @(Get-MenuItems $false)
        foreach ($p in $pairs) {
            $key = ($items | Where-Object { $_.Action -eq $p.Groups[1].Value }).Key
            $p.Groups[2].Value | Should -Be $(if ($key -eq 'dashboard') { '' } else { $key })
        }
        @($pairs | ForEach-Object { $_.Groups[2].Value } | Where-Object { $_ }) + 'settings' | Sort-Object | Should -Be @($MenuPageKeys | Sort-Object)
    }
    It 'can be set by programs that are not administrator' {
        $signal = New-MainWindowSignal
        try {
            $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
            $mine = @($signal.GetAccessControl().GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference -eq $me })
            "$($mine.EventWaitHandleRights)" | Should -Match 'Modify'
            "$($mine.EventWaitHandleRights)" | Should -Not -Match 'FullControl|ChangePermissions'
        } finally { $signal.Dispose() }
    }
    It 'has names of its own per copy' {
        $one = Get-MainWindowName 'Main'
        $Run = @{ LogRoot = Join-Path $TestTemp 'another copy' }
        Get-MainWindowName 'Main' | Should -Not -Be $one
        Get-MainWindowName 'Open' | Should -Match '^Local\\UpdateWindows-Open-[0-9A-F]{16}$'
    }
    It 'is not the same one after an update, and stays the same for a window that is open' {
        Mock Get-AppVersion { $script:version }
        $was = $script:MainWindowVersion
        try {
            $script:MainWindowVersion = $null; $script:version = '1.0.0'
            $old = Get-MainWindowName 'Main'
            $script:version = '1.0.1'
            Get-MainWindowName 'Main' | Should -Be $old
            $script:MainWindowVersion = $null   # as in a new process
            Get-MainWindowName 'Main' | Should -Not -Be $old
        } finally { $script:MainWindowVersion = $was }
    }
}

Describe 'Opening from outside' {
    BeforeEach {
        $script:opened = @()
        Mock Show-Menu { $script:opened += "$Page|$Open|$($Pick.Run)|$($Pick.Name)" }
        Mock Close-Splash { $script:opened += 'splash closed' }
    }
    AfterEach { Exit-MainWindow }
    It 'opens the main window with the tool' {
        Show-MenuWindow $RepoRoot 'Logs'
        Exit-MainWindow
        Show-MenuWindow $RepoRoot 'dashboard'
        Exit-MainWindow
        Show-MenuWindow $RepoRoot 'undo' (Get-UndoLink '2026-12-01 03:00' 'git')
        $script:opened | Should -Be @('|logs||', '|||', '|undo|2026-12-01 03:00|git')
    }
    It 'has the window that is open show it, and ends' {
        $other = Start-OtherWindow -Takes
        try {
            Show-MenuWindow $RepoRoot 'Biggest'
            $other.Shared.Got | Should -Be 'biggest'
            Show-MenuWindow $RepoRoot 'Dashboard'   # only to the front
            $other.Shared.Got | Should -Be ''
        } finally { Stop-OtherWindow $other }
        $script:opened | Should -Be @('splash closed', 'splash closed')
    }
    It 'opens one when that window does not answer, and leaves nothing behind' {
        $other = Start-OtherWindow
        try { Send-MenuRequest 'logs' -Answer 300 | Should -BeFalse } finally { Stop-OtherWindow $other }
        Get-ChildItem (Join-Path $Run.LogRoot 'state') -Filter 'open-*' | Should -BeNullOrEmpty
        Send-MenuRequest 'logs' | Should -BeFalse   # gone: this one is the main window now
        $script:MainWindowMutex | Should -Not -BeNullOrEmpty
    }
    It 'only does an entry without a page' {
        Mock Invoke-MenuItem { $null }
        Show-MenuWindow $RepoRoot 'Report'
        Should -Invoke Invoke-MenuItem -Times 1 -Exactly -ParameterFilter { $Item.Action -eq 'Report' }
        $script:opened | Should -Be @('splash closed')
    }
}

Describe 'The window that is asked' {
    BeforeAll {
        $state = Join-Path $Run.LogRoot 'state'
        New-Item -ItemType Directory -Force $state | Out-Null
    }
    BeforeEach {
        $script:did = @()
        Mock Start-MenuKey { $script:did += "$Key|$($Pick.Name)|$AtPage" }
        $ui = New-MenuForm $RepoRoot
        [void](New-Object Windows.Interop.WindowInteropHelper $ui.Window).EnsureHandle()
        $ui.Signal = New-Object Threading.AutoResetEvent $false
    }
    AfterEach { $ui.Window.Close(); $ui.Signal.Dispose(); Exit-MainWindow; Remove-Item "$state\open-*" }
    It 'opens the page asked for last, and takes the requests away' {
        Set-Content "$state\open-1.txt" 'logs' -NoNewline; (Get-Item "$state\open-1.txt").LastWriteTime = (Get-Date).AddSeconds(-5)
        Set-Content "$state\open-2.txt" (Get-UndoLink '2026-12-01 03:00' 'git') -NoNewline
        Receive-MenuRequest $ui
        $script:did | Should -BeNullOrEmpty   # nobody set the event
        [void]$ui.Signal.Set(); Receive-MenuRequest $ui
        $script:did | Should -Be @('undo|git|True')
        Get-ChildItem $state -Filter 'open-*' | Should -BeNullOrEmpty
    }
    It 'opens nothing for <Why>' -ForEach @(
        @{ Why = 'something it does not know'; Text = 'cleanup'; Then = { } }
        @{ Why = 'a request left from before'; Text = 'logs'; Then = { (Get-Item "$state\open-1.txt").LastWriteTime = (Get-Date).AddMinutes(-5) } }
        @{ Why = 'a window at work'; Text = 'logs'; Then = { $ui.Window.Content.IsEnabled = $false } }
        @{ Why = 'an entry that is being done'; Text = 'logs'; Then = { $ui.Opening = 'support' } }
    ) {
        Set-Content "$state\open-1.txt" $Text -NoNewline
        . $Then
        [void]$ui.Signal.Set(); Receive-MenuRequest $ui
        $script:did | Should -BeNullOrEmpty
        Get-ChildItem $state -Filter 'open-*' | Should -BeNullOrEmpty
    }
    It 'does not answer while it closes' {
        Set-Content "$state\open-1.txt" 'logs' -NoNewline
        $ui.Leaving = $true
        [void]$ui.Signal.Set(); Receive-MenuRequest $ui
        Test-Path "$state\open-1.txt" | Should -BeTrue
    }
}

Describe 'Opening at a tool' {
    It 'says so until the tool is there, on its page, and shows the page when nothing opened' {
        $ui = New-MenuForm $RepoRoot
        try {
            Show-MenuWait $ui
            "$($ui.Wait.Visibility) $($ui.Scroll.Visibility)" | Should -Be 'Visible Collapsed'
            Get-TestTexts $ui.Wait | Should -Contain 'Opening...'
            Mock Update-MenuForm { }
            Mock Invoke-MenuItem { 'No logs yet.' }
            Mock Show-Message { $script:shown = "$($ui.Wait.Visibility) $($ui.Scroll.Visibility)" }
            Invoke-MenuKey $ui 'logs' -AtPage
            $script:shown | Should -Be 'Collapsed Visible'
            $ui.Page | Should -Be 'Reports'
        } finally { $ui.Window.Close() }
    }
    It 'gives the run and the app to the window for going back' {
        Mock Show-UndoWindow { "$PickRun|$PickName" }
        $item = Get-MenuItems $false | Where-Object { $_.Key -eq 'undo' }
        Invoke-MenuItem $item $RepoRoot @() -Pick @{ Run = 'r'; Name = 'n' } | Should -Be 'r|n'
        Invoke-MenuItem $item $RepoRoot @() | Should -Be '|'
    }
    It 'waits with the next one until the entry before is done' {
        $ui = New-MenuForm $RepoRoot
        try {
            Mock Invoke-MenuKey { $script:next = $Key }
            $script:next = ''
            $ui.Opening = 'settings'
            Start-MenuKey $ui 'logs'
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            $script:next | Should -Be ''
            $ui.Next.Key | Should -Be 'logs'
            $ui.Opening = $null
            Start-MenuKey $ui 'logs'
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            $script:next | Should -Be 'logs'
            $ui.Next | Should -BeNullOrEmpty
        } finally { $ui.Window.Close() }
    }
}
