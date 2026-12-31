# The page of the first time (launcher\FirstStart.cs). What it does is in App.Tests.ps1.

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'The program calls the answers from its own code')]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-WindowTypes
    Add-AppCode
    $Ui = [UpdateWindowsApp.Ui]; $Engine = [UpdateWindowsApp.Engine]; $Message = [UpdateWindowsApp.Message]
    $Ui::OffScreen = $true; [UpdateWindowsApp.HostWindow]::Quick = $true
    $RealLock = [UpdateWindowsApp.Runs]::LockName
    [UpdateWindowsApp.Runs]::LockName = "Local\UpdateWindowsTest-$PID-$(Get-Random)"
    $Message::Answer = { param($text) $global:Said = $text; 'OK' }
    $Engine::Fake = { param($what, $with) if ($what -eq 'Set-FirstStart') { $global:Chosen = $with; if ($global:Fails) { throw $global:Fails }; return }; $global:Found }
    function Wait-Ui([scriptblock]$Until) {
        $end = [datetime]::UtcNow.AddSeconds(8)
        do {
            [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
            if (& $Until) { return }
            Start-Sleep -Milliseconds 5
        } while ([datetime]::UtcNow -lt $end)
        throw "Waited for nothing: $Until"
    }
    function Invoke-Click($Button) { [void][Windows.Controls.Primitives.ButtonBase].GetMethod('OnClick', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($Button, @()) }
    function New-Found([hashtable]$Choices = @{}, [string]$Other, [string[]]$Days = @('Mon'), [bool]$Wakes) {
        $all = @{ Schedule = $true; Tray = $true; Desktop = $false; Pip = $false; Bin = $true; Owner = $null; WrongAccount = $false }
        foreach ($k in $Choices.Keys) { $all[$k] = $Choices[$k] }
        $global:Settings1 = @{ ScheduleDays = $Days; ScheduleTime = '03:00'; ScheduleWakePC = $Wakes }
        $global:Found = @{ Other = $Other; Choices = $all; Days = $(if ($Days.Count -ge 7) { 'day' } else { $Days -join ', ' }); Time = '03:00'; Wakes = $Wakes; WrongText = Get-OtherAccountText }
    }
    function Open-Page { $script:page = New-Object UpdateWindowsApp.FirstStartPage; $script:shown = [UpdateWindowsApp.PageWindow]::Show($page); Wait-Ui { $page.Bin } }
}
AfterAll {
    $Engine::Fake = $null; $Message::Answer = $null; $Ui::OffScreen = $false; [UpdateWindowsApp.HostWindow]::Quick = $false; [UpdateWindowsApp.Runs]::LockName = $RealLock
    Remove-Variable Said, Chosen, Fails, Found, Settings1 -Scope Global -ErrorAction SilentlyContinue
    Remove-TestFolder
}

Describe 'The program''s first page' {
    BeforeEach { $global:Said = $null; $global:Chosen = $null; $global:Fails = $null }
    It 'offers what fits: <Case>' -ForEach @(
        @{ Case = 'a new PC'; With = @{}; Says = "Every Mon at 03:00, while you're signed in. *"; Off = '' }
        @{ Case = 'every day, waking the PC'; With = @{ Days = [string[]](1..7); Wakes = $true }; Says = "Every day at 03:00, while you're signed in, also when the PC sleeps (it wakes it). *"; Off = '' }
        @{ Case = 'another copy'; With = @{ Other = 'C:\Old one'; Days = [string[]]@('Mon', 'Fri') }; Says = 'Every Mon, Fri at 03:00, *'; Off = '' }
        @{ Case = 'someone else''s schedule'; With = @{ Choices = @{ Owner = 'Anna'; Schedule = $false } }; Says = 'Anna already has this PC updated by itself. That is enough for the whole PC.'; Off = 'Schedule' }
        @{ Case = 'another account''s password'; With = @{ Choices = @{ WrongAccount = $true; Schedule = $false; Tray = $false } }; Says = '*'; Off = 'Schedule Tray Desktop' }
    ) {
        New-Found @With
        Open-Page
        try {
            $texts = @(Get-TestTexts $page.Root)
            $texts[0] | Should -Be 'Welcome to Update Windows'
            foreach ($t in 'Run by itself', 'Icon by the clock', 'Desktop shortcut', 'Update all Python packages', 'Empty old things from the Recycle Bin') { $texts | Should -Contain $t }
            $texts[[array]::IndexOf($texts, 'Run by itself') + 1] | Should -BeLike $Says
            if ($Found.Choices.WrongAccount) { $texts | Should -Contain (Get-OtherAccountText) }
            [bool]$page.Bring | Should -Be ([bool]$Found.Other)
            if ($Found.Other) { $page.Bring.IsChecked | Should -BeTrue; $texts -join ' ' | Should -BeLike '*Copies them from C:\Old one.*' }
            foreach ($k in 'Schedule', 'Tray', 'Desktop', 'Pip', 'Bin') { "$k $($page.$k.IsChecked) $($page.$k.IsEnabled)" | Should -Be "$k $([bool]$Found.Choices[$k]) $($k -notin ($Off -split ' '))" }
            "$($page.StartButton.Content) $($page.StartButton.IsDefault) $($page.CloseButton.Content) $($page.CloseButton.IsCancel)" | Should -Be 'Continue True Not now True'
        } finally { $page.Close(); [void](Wait-App $shown) }
    }
    It 'does what was chosen, and is answered then' {
        New-Found -Other 'C:\Old'
        Open-Page
        $page.Tray.IsChecked = $false; $page.Pip.IsChecked = $true
        Invoke-Click $page.StartButton
        [void](Wait-App $shown)
        $page.Answered | Should -BeTrue
        $all = @{}; for ($i = 0; $i -lt $Chosen.Count; $i += 2) { $all[$Chosen[$i]] = $Chosen[$i + 1] }
        if ($all.Count -eq 0) { throw 'nothing chosen' }
        $c = @($Chosen | Where-Object { $_ -is [hashtable] })[0]
        'Bring', 'Schedule', 'Tray', 'Desktop', 'Pip', 'Bin' | ForEach-Object { "$_ $($c[$_])" } | Should -Be @('Bring True', 'Schedule True', 'Tray False', 'Desktop False', 'Pip True', 'Bin True')
        $Chosen | Should -Contain 'C:\Old'
    }
    It 'comes again after "Not now"' {
        New-Found; Open-Page
        Invoke-Click $page.CloseButton; [void](Wait-App $shown)
        $page.Answered | Should -BeFalse; $Chosen | Should -BeNullOrEmpty
    }
    It 'waits for the end of a run before it brings the other copy''s things over' {
        New-Found -Other 'C:\Old'; Open-Page
        $lock = New-Object Threading.Mutex($true, [UpdateWindowsApp.Runs]::LockName)
        try { Invoke-Click $page.StartButton; Wait-Ui { $Said } } finally { $lock.ReleaseMutex(); $lock.Dispose() }
        $Said | Should -Be 'A run is going on. Continue once it has finished.'
        $Chosen | Should -BeNullOrEmpty
        $page.Close(); [void](Wait-App $shown)
    }
    It 'stays open, and says why, when it does not work' {
        New-Found; $global:Fails = 'no access'; Open-Page
        Invoke-Click $page.StartButton; Wait-Ui { $Said }
        $Said | Should -BeLike '*no access*'
        Wait-Ui { $page.StartButton.Content -eq 'Continue' }
        $page.Answered | Should -BeFalse; $page.Window.IsVisible | Should -BeTrue
        $page.Close(); [void](Wait-App $shown)
        Remove-Item (Join-Path $LogRoot 'window-errors.log') -ErrorAction SilentlyContinue
    }
}
