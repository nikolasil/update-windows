# The icon by the clock: what its buttons do (launcher\Tray.cs), and starting it (lib\Tray.ps1).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Add-AppCode
    $tray = [UpdateWindowsApp.Tray]; $app = [UpdateWindowsApp.App]
    $log = Join-Path $LogRoot 'window-errors.log'
}
AfterAll { Remove-TestFolder }

Describe 'What the buttons of the icon by the clock do' {
    BeforeEach {
        $did = New-Object 'System.Collections.Generic.List[string]'
        $status = New-Object UpdateWindowsApp.Status
        $app::Start = [Action[string[]]]{ param($Options) $did.Add("start $($Options -join '|')") }.GetNewClosure()
        $app::Open = [Action[string]]{ param($Path) $did.Add("open $Path") }.GetNewClosure()
        $tray::Tip = [Action[string]]{ param($Text) $did.Add("tip $Text") }.GetNewClosure()
        $tray::Read = [Func[bool, UpdateWindowsApp.Status]]{ $status }.GetNewClosure()
        $tray::AskToStop = [Action]{ $did.Add('stopped') }.GetNewClosure()
        $tray::Going = [Func[bool]]{ $true }
        Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue
    }
    It 'starts <With> for <Key>' -ForEach @(
        @{ Key = 'update'; With = '-Window|Run' }
        @{ Key = 'check'; With = '-Window|Run|-Check' }
        @{ Key = 'progress'; With = '-Window|Progress' }
        @{ Key = 'settings'; With = '-Settings' }
        @{ Key = 'home'; With = '-Window|Dashboard' }
        @{ Key = 'AllReports'; With = '-Window|AllReports' }
        @{ Key = 'Logs'; With = '-Window|Logs' }
    ) {
        $tray::Do($Key)
        $did | Should -Be "start $With"
    }
    It 'opens the last report and the history, and says so when there is none' {
        $tray::Do('report'); $tray::Do('history')
        $did | Should -Be @('tip No reports yet.', 'tip No runs recorded yet.')
        $did.Clear()
        $page = Join-Path $TestTemp 'page.html'; Set-Content $page 'x'
        $status.Report = $page; $status.HistoryPage = "$page.gone"
        $tray::Do('report'); $tray::Do('history')
        $did | Should -Be @("open $page", 'tip No runs recorded yet.')
    }
    It 'says when something fails, and writes it down' {
        $app::Start = [Action[string[]]]{ throw 'oops' }
        { $tray::Do('update') } | Should -Not -Throw
        $did | Should -Be "tip That didn't work: oops"
        $log | Should -FileContentMatch 'Tray icon: .*oops'
    }
    It 'asks before it stops a run' {
        $asked = @{}
        $tray::Ask = [Func[string, string, bool]]{ param($Text, $Yes) $asked.Text = $Text; $asked.Yes = $Yes; $false }.GetNewClosure()
        $tray::Do('stop')
        $did.Count | Should -Be 0
        $asked.Yes | Should -Be 'Stop the run'
        $tray::Ask = [Func[string, string, bool]]{ $true }
        $tray::Do('stop')
        $did | Should -Be @('stopped', "tip Stopping the run. Its window says when it's done; the report lists what was stopped.")
        $did.Clear(); $tray::Going = [Func[bool]]{ $false }
        $tray::Do('stop')
        $did | Should -Be 'tip No run is going on.'
    }
    It 'asks and answers in the words of the menu, with the step it is on' {
        $asked = @{}
        $p = New-Object UpdateWindowsApp.RunProgress; $p.Step = 'winget apps'; $p.Number = 5; $p.Total = 26; $p.StepStarted = Get-Date
        $status.Progress = $p
        $tray::Ask = [Func[string, string, bool]]{ param($Text) $asked.App = $Text; $true }.GetNewClosure()
        $tray::Do('stop')
        $asked.App | Should -BeLike "Stop the run?`n`nIt's on step 5 of 26, winget apps (just started). That step is stopped where it is, so what it was installing may be half done, and the steps after it are not run. What is already updated stays. Run it again later for the rest."
        $did | Should -Be @('stopped', "tip Stopping the run. Its window says when it's done; the report lists what was stopped.")
    }
    It 'says so when several steps go on' {
        $asked = @{}
        $status.Progress = [UpdateWindowsApp.RunProgress]@{ Step = 'winget apps'; Number = 5; Total = 26; Others = 3; StepStarted = Get-Date }
        $tray::Ask = [Func[string, string, bool]]{ param($Text) $asked.App = $Text; $false }.GetNewClosure()
        $tray::Do('stop')
        $asked.App | Should -BeLike "*It's on step 5 of 26, winget apps and 3 more (just started). The 4 steps going on now are stopped where they are*"
    }
    It 'has a plain menu for when the panel cannot be made' {
        $menu = $tray::MakeMenu()
        try {
            @($menu.Items | ForEach-Object Tag) | Should -Be @('home', 'report', 'update', 'settings', 'close')
            $menu.Items[0].PerformClick()
            $did | Should -Be 'start -Window|Dashboard'
        } finally { $menu.Dispose() }
    }
}

Describe 'The icon by the clock after an update' {
    BeforeAll { $copy = Join-Path $TestTemp 'copy'; New-Item -ItemType Directory -Force $copy | Out-Null; $app::Use($copy, $LogRoot) }
    AfterAll { $app::Use($RepoRoot, $LogRoot) }
    It 'starts again for another version only, also an older one' {
        Set-Content "$copy\VERSION" '1.8.0'
        $tray::Updated('1.8.0') | Should -BeFalse
        Set-Content "$copy\VERSION" '1.9.0'
        $tray::Updated('1.8.0') | Should -BeTrue
        Set-Content "$copy\VERSION" '1.7.0'
        $tray::Updated('1.8.0') | Should -BeTrue
        Set-Content "$copy\VERSION" ''
        $tray::Updated('1.8.0') | Should -BeFalse
        Remove-Item "$copy\VERSION"   # for a moment, during the update
        $tray::Updated('1.8.0') | Should -BeFalse
    }
    It 'is told by the installer, by the name both know' {
        $signal = New-Object Threading.EventWaitHandle($false, 'AutoReset', $tray::SignalName(987654321))
        try {
            Mock Get-ScriptProcesses { [pscustomobject]@{ ProcessId = 987654321; Name = $LauncherName }, [pscustomobject]@{ ProcessId = 987654322; Name = $LauncherName }, [pscustomobject]@{ ProcessId = 1; Name = 'powershell.exe' } }
            Mock Write-Host { }
            Send-TrayLook $copy
            $signal.WaitOne(0) | Should -BeTrue
            Should -Invoke Write-Host -Times 1 -Exactly   # the one that has no such event
        } finally { $signal.Dispose() }
    }
}

Describe 'Starting the icon by the clock' {
    BeforeAll {
        $stale = $app.Assembly.GetType('Launcher').GetMethod('Stale', [Reflection.BindingFlags]'NonPublic, Static')
        function Test-Stale { $stale.Invoke($null, @([string]$copy, [string](Join-Path $copy $LauncherName))) }
    }
    BeforeEach {
        $copy = Join-Path $TestTemp "git-$(Get-Random)"
        New-Item -ItemType Directory -Force "$copy\lib", "$copy\installer" | Out-Null
        Copy-Item "$RepoRoot\VERSION" $copy; Copy-Item "$RepoRoot\launcher" $copy -Recurse
        Copy-Item "$RepoRoot\lib\app.ico", "$RepoRoot\lib\Colors.csv", "$RepoRoot\lib\Styles.xaml" "$copy\lib"
        Copy-Item "$RepoRoot\installer\Build-Launcher.ps1" "$copy\installer"
        $exe = Join-Path $copy $LauncherName
        Mock Start-Process { }
        Mock Show-Message { }
    }
    It 'builds the program when a git copy has none, or an older one, and only then' {
        Start-TrayIcon $copy
        $exe | Should -Exist
        Test-Stale | Should -BeFalse
        $first = (Get-Item $exe).LastWriteTimeUtc
        Start-TrayIcon $copy
        (Get-Item $exe).LastWriteTimeUtc | Should -Be $first
        # The program itself and this look at the same files. One from "tomorrow" doesn't have it built for ever.
        (Get-Item "$copy\lib\Colors.csv").LastWriteTimeUtc = [datetime]::UtcNow.AddDays(1)
        Test-Stale | Should -BeTrue
        $held = [IO.File]::Open($exe, 'Open', 'Read', 'Read, Delete')   # as a running program: it can only be moved
        try { Start-TrayIcon $copy } finally { $held.Dispose() }
        (Get-Item $exe).LastWriteTimeUtc | Should -BeGreaterThan $first
        Test-Stale | Should -BeFalse
        Should -Invoke Start-Process -Times 3 -Exactly -ParameterFilter { $FilePath -eq $exe -and "$ArgumentList" -eq '-Tray' }
        Should -Invoke Show-Message -Times 0 -Exactly
    }
    It 'says so when it cannot be built, and keeps the one there' {
        Set-Content $exe 'x'; (Get-Item $exe).LastWriteTimeUtc = [datetime]::UtcNow.AddYears(-20)
        Set-Content "$copy\launcher\Tray.cs" 'not C#'
        Start-TrayIcon $copy
        Should -Invoke Start-Process -Times 0 -Exactly
        Should -Invoke Show-Message -Times 1 -Exactly
        Get-Content $exe | Should -Be 'x'
    }
    It 'starts the one there when a newer one cannot be built' {
        Start-TrayIcon $copy
        Set-Content "$copy\launcher\Tray.cs" 'not C#'
        (Get-Item "$copy\launcher\Tray.cs").LastWriteTimeUtc = [datetime]::UtcNow.AddDays(1)
        Start-TrayIcon $copy
        Should -Invoke Start-Process -Times 2 -Exactly
        Should -Invoke Show-Message -Times 0 -Exactly
    }
    It 'never goes round in circles with a program that comes back' {
        Mock Start-Process { $script:mark = $env:UPDATE_WINDOWS_TRAY }
        Mock Update-Launcher { }
        Start-TrayIcon $copy
        $script:mark | Should -Be '1'
        $env:UPDATE_WINDOWS_TRAY | Should -BeNullOrEmpty
        $env:UPDATE_WINDOWS_TRAY = '1'   # it came back: built again, whatever the dates say
        Start-TrayIcon $copy
        $script:mark | Should -Be '2'
        Should -Invoke Update-Launcher -Times 1 -Exactly -ParameterFilter { $Force }
        $env:UPDATE_WINDOWS_TRAY = '2'
        Start-TrayIcon $copy
        Should -Invoke Start-Process -Times 2 -Exactly
        Should -Invoke Show-Message -Times 1 -Exactly
        # A file that has nothing to do with it doesn't count, on either side.
        [IO.File]::WriteAllText("$copy\launcher\desktop.ini", 'x'); (Get-Item "$copy\launcher\desktop.ini").Attributes = 'Hidden'
        @(Get-LauncherSource $copy).Name | Should -Not -Contain 'desktop.ini'
        Set-Content $exe 'x'; (Get-Item $exe).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(1); (Get-Item "$copy\launcher\desktop.ini" -Force).LastWriteTimeUtc = [datetime]::UtcNow.AddHours(2)
        Test-Stale | Should -BeFalse
    }
    It 'builds nothing in an installed copy' {
        Set-Content "$copy\installed.txt" 'x'
        Start-TrayIcon $copy
        $exe | Should -Not -Exist
        Should -Invoke Show-Message -Times 1 -Exactly
        Set-Content $exe 'x'; (Get-Item $exe).LastWriteTimeUtc = [datetime]::UtcNow.AddYears(-20)
        Test-Stale | Should -BeFalse
        Start-TrayIcon $copy
        Should -Invoke Start-Process -Times 1 -Exactly
    }
}
