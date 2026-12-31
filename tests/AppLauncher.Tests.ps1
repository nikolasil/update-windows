# Starting "Update Windows.exe" (launcher\Launcher.cs, ShellStart.cs), and update.ps1 handing its windows to it (Start-AppWindow).
# Only starts that end by themselves and show nothing; none that Windows asks a question for.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    $Folder = Join-Path $TestTemp 'program'; New-Item -ItemType Directory -Force (Join-Path $Folder 'launcher') | Out-Null
    $Exe = Join-Path $Folder 'Update Windows.exe'; $Did = Join-Path $Folder 'did.txt'; $Source = Join-Path $Folder 'launcher\a.cs'
    [void](& (Join-Path $RepoRoot 'installer\Build-Launcher.ps1') -Out $Exe)
    Set-Content (Join-Path $Folder 'VERSION') '1.9.0'
    # In place of the real one: only writes down that it was started.
    Set-Content (Join-Path $Folder 'update.ps1') 'Add-Content (Join-Path $PSScriptRoot "did.txt") ($args -join " ")'
    Set-Content $Source '//'
    New-Item -ItemType Directory -Force (Join-Path $Folder 'lib') | Out-Null
    foreach ($f in 'launcher\app.manifest', 'lib\Colors.csv', 'lib\Styles.xaml', 'lib\app.ico') { Set-Content (Join-Path $Folder $f) 'x'; (Get-Item (Join-Path $Folder $f)).LastWriteTime = (Get-Date).AddDays(-2) }
    # Runs it to its end; what update.ps1 was started with meanwhile, if it was.
    function Start-Exe([string[]]$Options, [switch]$Old, [switch]$FromScript) {
        Remove-Item $Did -ErrorAction SilentlyContinue
        (Get-Item $Source).LastWriteTime = (Get-Date).AddDays($(if ($Old) { 1 } else { -1 }))
        if ($FromScript) { $env:UPDATE_WINDOWS_STARTED = 1 }
        try { $p = Start-Process $Exe -ArgumentList $Options -PassThru } finally { $env:UPDATE_WINDOWS_STARTED = $null }
        [void]$p.Handle
        if (-not $p.WaitForExit(20000)) { $p.Kill(); throw "It didn't end." }
        $p.ExitCode | Should -Be 0
        if ($Old -and -not $FromScript) { $end = (Get-Date).AddSeconds(15); while (-not (Test-Path $Did) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 50 }; Start-Sleep -Milliseconds 300 }
        if (Test-Path $Did) { @(Get-Content $Did) }
    }
}
AfterAll { Remove-TestFolder }

Describe 'Starting the program' {
    It 'is known to have the windows in it; another file is not' { Test-WindowProgram $Exe | Should -BeTrue; Test-WindowProgram $Source | Should -BeFalse }
    It 'ends by itself with nothing to show: <_>' -ForEach '-MorningSummary', '-Link update-windows:cleanup', '-Link update-windows:dashboard -Uninstall', '-Window' { Start-Exe @($_ -split ' ') | Should -BeNullOrEmpty }
    It 'has update.ps1 build a new one when it is older than its files, once' { Start-Exe '-MorningSummary' -Old | Should -Be @('-MorningSummary') }
    It 'does not go back to update.ps1 when that started it' { Start-Exe '-MorningSummary' -Old -FromScript | Should -BeNullOrEmpty }
    It 'loads nothing of WPF or PowerShell for <Case>' -ForEach @(@{ Case = 'the icon by the clock'; What = 'tray' }, @{ Case = 'a summary that waits'; What = 'summary' }) {
        $dir = Join-Path $TestTemp $What; New-Item -ItemType Directory -Force (Join-Path $dir 'update-logs\state') | Out-Null
        Set-Content (Join-Path $dir 'VERSION') '1.9.0'
        '{"Run": "r", "Title": "t", "Lines": ["a"]}' | Set-Content (Join-Path $dir 'update-logs\state\morning-summary.json')
        [void](& (Join-Path $RepoRoot 'installer\Build-Launcher.ps1') -Library -Out (Join-Path $dir 'app.dll'))
        Add-Type -OutputAssembly (Join-Path $dir 'try.exe') -OutputType WindowsApplication -ReferencedAssemblies (Join-Path $dir 'app.dll'), 'System.Windows.Forms' -TypeDefinition @'
using System; using System.IO; using System.Threading;
static class Try {
    [STAThread] static void Main(string[] a) {
        UpdateWindowsApp.App.Use(a[1], Path.Combine(a[1], "update-logs"));
        var t = new Thread(delegate() {
            Thread.Sleep(1500);
            string all = "";
            foreach (var x in AppDomain.CurrentDomain.GetAssemblies()) all += x.GetName().Name + "\r\n";
            File.WriteAllText(Path.Combine(a[1], "loaded.txt"), all);
            if (a[0] == "tray") System.Windows.Forms.Application.Exit(); else Environment.Exit(0);
        });
        t.IsBackground = true; t.Start();
        if (a[0] == "tray") UpdateWindowsApp.Tray.Run(@"Local\UpdateWindowsTest-" + Guid.NewGuid()); else Summary(a);
    }
    static void Summary(string[] a) {
        UpdateWindowsApp.MorningSummary.Idle = delegate { return 5; };   // nobody is there
        UpdateWindowsApp.WindowStart.Run(UpdateWindowsApp.Wish.Of(new[] { "-MorningSummary" }), null, null);
    }
}
'@
        $p = Start-Process (Join-Path $dir 'try.exe') -ArgumentList $What, "`"$dir`"" -PassThru
        if (-not $p.WaitForExit(20000)) { $p.Kill(); throw "It didn't end." }
        $loaded = @(Get-Content (Join-Path $dir 'loaded.txt'))
        $loaded | Should -Contain 'app'
        @($loaded | Where-Object { $_ -match '^(Presentation|WindowsBase|System\.Xaml|System\.Management\.Automation|WindowsForms)' }) | Should -BeNullOrEmpty
    }
}

Describe 'update.ps1 opening a window' {
    BeforeAll { Mock Update-Launcher { }; Mock Test-WindowProgram { $true }; Mock Show-Message { }; Mock Start-Process { } }
    It 'has the program show it: <Line>' -ForEach @(
        @{ With = @{ Menu = $true }; Line = '-Menu' }, @{ With = @{ EditSettings = $true }; Line = '-Settings' }, @{ With = @{ MorningSummary = $true }; Line = '-MorningSummary' }
        @{ With = @{ Window = 'Logs' }; Line = '-Window Logs' }, @{ With = @{ Link = 'update-windows:dashboard' }; Line = '-Link update-windows:dashboard' }
        @{ With = @{ Window = 'Run'; Check = $true }; Line = '-Window Run -Check' }, @{ With = @{ Window = 'Run'; Only = 'winget apps', 'git' }; Line = '-Window Run -Only winget apps,git' }
    ) {
        Start-AppWindow $Folder $With
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq $Exe -and "$ArgumentList".Replace('"', '') -eq $Line }
        $env:UPDATE_WINDOWS_STARTED | Should -BeNullOrEmpty
    }
    It 'says so when there is no program with the windows, and starts nothing' {
        Mock Test-WindowProgram { $false }
        Start-AppWindow $Folder @{ Menu = $true }
        Should -Invoke Start-Process -Times 0
        Should -Invoke Show-Message -Times 1
    }
}
