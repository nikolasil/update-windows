# The window kept ready: its task, and the hidden window that waits until it's asked for.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    # Sets the event $Name once it's there, from another thread (the window's own waits), after writing $Text to $File.
    function Start-Asking([string]$Name, [string]$File, [string]$Text) {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($Name, $File, $Text)
            for ($i = 0; $i -lt 1500; $i++) {
                $signal = $null
                if ([Threading.EventWaitHandle]::TryOpenExisting($Name, [ref]$signal)) {
                    if ($File) { [IO.File]::WriteAllText($File, $Text) }
                    [void]$signal.Set(); $signal.Dispose(); return
                }
                Start-Sleep -Milliseconds 20
            }
        }.ToString()).AddArgument($Name).AddArgument($File).AddArgument($Text)
        @{ Shell = $ps; Work = $ps.BeginInvoke() }
    }
    function Stop-Asking($Asking) { [void]$Asking.Shell.EndInvoke($Asking.Work); $Asking.Shell.Dispose() }
    $state = Join-Path $Run.LogRoot 'state'
    New-Item -ItemType Directory -Force $state | Out-Null
}
AfterAll { Exit-MainWindow; Remove-TestFolder }

Describe 'The window kept ready' {
    BeforeEach {
        $script:shown = $null
        Mock Show-UiWindow { $script:shown = "$($Ui.Page)|$($Ui.First.Key)|$([bool]$Ui.Signal)"; $Ui.Window.Close() }
        Mock Start-StandbyWindow { }
        Mock Get-StandbyTask { 'task' }
        Mock Test-FirstStart { $false }
    }
    AfterEach { Exit-MainWindow; Remove-Item "$state\open-*" }
    It 'shows itself when asked for <What>, and has the next one start afterwards' -ForEach @(
        @{ What = 'nothing special'; Text = ''; Then = 'Home||True' }
        @{ What = 'a page'; Text = 'logs'; Then = 'Reports|logs|True' }
        @{ What = 'the settings'; Text = 'settings'; Then = 'Home|settings|True' }
        @{ What = 'Home'; Text = 'update-windows:dashboard'; Then = 'Home||True' }
        @{ What = 'something it must not do'; Text = 'cleanup'; Then = 'Home||True' }
    ) {
        $asking = Start-Asking (Get-MainWindowName 'Open') "$state\open-1.txt" $Text
        try { Show-StandbyWindow $RepoRoot } finally { Stop-Asking $asking }
        $script:shown | Should -Be $Then
        Test-Path "$state\open-1.txt" | Should -BeFalse
        $script:MainWindowMutex | Should -BeNullOrEmpty
        Should -Invoke Start-StandbyWindow -Times 1 -Exactly
    }
    It 'ends unseen when it is told to' {
        $asking = Start-Asking (Get-StandbyStopName)
        try { Show-StandbyWindow $RepoRoot } finally { Stop-Asking $asking }
        $script:shown | Should -BeNullOrEmpty
        $script:MainWindowMutex | Should -BeNullOrEmpty
        Should -Invoke Start-StandbyWindow -Times 0 -Exactly
    }
    It 'does not measure the cleanup or show anything while it waits' {
        Mock Update-MenuCleanup { }
        Mock Wait-MenuRequest { $Ui.Signal = New-MainWindowSignal; $script:visible = $Ui.Window.IsVisible; $false }
        Show-StandbyWindow $RepoRoot
        $script:visible | Should -BeFalse
        Should -Invoke Update-MenuCleanup -Times 0 -Exactly
    }
    It 'is not loaded <Why>' -ForEach @(
        @{ Why = 'when it is switched off'; Set = { Mock Get-StandbyTask { $null } } }
        @{ Why = 'before the first start'; Set = { Mock Test-FirstStart { $true } } }
        @{ Why = 'while a main window is open'; Set = { Mock Enter-MainWindow { $false } } }
    ) {
        . $Set
        Mock Show-Menu { }
        Show-StandbyWindow $RepoRoot
        Should -Invoke Show-Menu -Times 0 -Exactly
    }
    It 'is told to stop in any version, but only in this copy' {
        $was = $script:MainWindowVersion
        try {
            $script:MainWindowVersion = '1.0.0'; $one = Get-StandbyStopName
            $script:MainWindowVersion = '1.0.1'; Get-StandbyStopName | Should -Be $one
            $Run = @{ LogRoot = Join-Path $TestTemp 'another copy' }
            Get-StandbyStopName | Should -Not -Be $one
        } finally { $script:MainWindowVersion = $was }
        { Stop-StandbyWindow } | Should -Not -Throw   # there is none
    }
}

Describe 'Its task' {
    It 'starts at sign-in as administrator, and not slower than other programs' {
        Mock Register-ScheduledTask { $script:made = @{ Principal = $Principal; Trigger = $Trigger; Settings = $Settings; Action = $Action } }
        Register-StandbyTask $RepoRoot
        "$($script:made.Principal.RunLevel)" | Should -Be 'Highest'
        $script:made.Trigger[0].Delay | Should -Be 'PT30S'
        $script:made.Settings.Priority | Should -Be 5
        $script:made.Settings.ExecutionTimeLimit | Should -Be 'PT0S'
        $does = $script:made.Action[0]
        $does.Arguments | Should -Match '-Standby$'
        Test-AppCommand "$($does.Execute) $($does.Arguments)" $RepoRoot | Should -BeTrue
    }
    It 'comes and goes with its switch, and goes with the program' {
        Mock Register-StandbyTask { }; Mock Unregister-StandbyTask { }; Mock Test-OtherAccount { $false }
        $off = Get-MenuItems $false | Where-Object { $_.Key -eq 'ready' }
        $on = Get-MenuItems $false -Ready $true | Where-Object { $_.Key -eq 'ready' }
        "$($off.Action) $($on.Action)" | Should -Be 'Ready NoReady'
        Invoke-MenuItem $off $RepoRoot @() | Should -BeNullOrEmpty
        Should -Invoke Register-StandbyTask -Times 1 -Exactly
        Invoke-MenuItem $on $RepoRoot @() | Should -BeNullOrEmpty
        Remove-UninstallItem ([pscustomobject]@{ Kind = 'Standby'; Target = $RepoRoot }) | Should -BeNullOrEmpty
        Should -Invoke Unregister-StandbyTask -Times 2 -Exactly
    }
    It 'is started again as the new version after an update' {
        Mock Get-ScheduledTask { }; Mock Test-OwnShortcut { $false }
        $script:did = @()
        Mock Stop-StandbyWindow { $script:did += 'stop' }; Mock Start-StandbyWindow { $script:did += 'start' }
        Update-OwnSetup $RepoRoot
        $script:did | Should -Be @('stop', 'start')
    }
}
