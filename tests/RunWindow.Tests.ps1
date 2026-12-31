# What a run writes for its window (lib\Logging.ps1), and
# starting without a terminal (lib\Session.ps1, launcher\).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
}
AfterAll { Remove-TestFolder }

Describe 'What a run writes for its window' {
    AfterEach { $Run.View = $null }
    It 'has the steps, what is running and how it ended' {
        $Run.Transcript = 'C:\x\run.log'
        Start-RunView 'run' 'Getting ready...'
        Set-RunViewSteps @('winget apps', 'npm')
        Set-RunViewStep 'winget apps' 'running'
        $v = Get-RunView $Run.LogRoot
        $v.Process | Should -Be $PID
        $v.Log | Should -Be 'C:\x\run.log'
        @($v.Steps | ForEach-Object State) | Should -Be @('running', 'waiting')
        Set-RunViewStep 'winget apps' 'OK' '2 updated'
        Set-RunViewStep 'Docker cleanup' 'skipped' 'not installed'   # never expected to run: not shown
        Set-RunViewStep 'WSL' 'running'                              # one that turned out to run
        @((Get-RunView $Run.LogRoot).Steps | ForEach-Object { "$($_.Name)=$($_.State)" }) | Should -Be @('winget apps=OK', 'npm=waiting', 'WSL=running')
    }
    It 'gets each step''s result from the runner' {
        Mock Write-Host { }
        Start-RunView 'run' ''
        Set-RunViewSteps @('One', 'Two', 'Three')
        Invoke-Step @{ Name = 'One'; Run = { '##note: fine' } }
        Invoke-StepGroup @(@{ Name = 'Two'; Run = { 'WARNING: look' } }, @{ Name = 'Three'; Run = { throw 'oops' } }) 2
        @((Get-RunView $Run.LogRoot).Steps | ForEach-Object { "$($_.Name)=$($_.State) $($_.Note)".Trim() }) | Should -Be @('One=OK fine', 'Two=OK (warnings)', 'Three=FAILED (oops)')
    }
    It 'does nothing without one' {
        Remove-Item (Get-RunViewPath) -ErrorAction SilentlyContinue
        Set-RunViewStep 'npm' 'running'
        Get-RunView $Run.LogRoot | Should -BeNullOrEmpty
    }
}



Describe 'Starting without a terminal' {
    It 'starts the launcher when the copy has it, or else a hidden PowerShell' {
        Mock Start-Process { }
        $copy = Join-Path $TestTemp 'start copy'
        New-Item -ItemType Directory -Force $copy | Out-Null
        Start-App $copy @('-Window', 'Run', '-Only', 'winget apps,npm')
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -like '*\powershell.exe' -and "$WindowStyle" -eq 'Hidden' -and "$ArgumentList" -like "*-File `"$copy\update.ps1`" -Window `"Run`" -Only `"winget apps,npm`"" }
        Set-Content (Join-Path $copy $LauncherName) 'x'
        Start-App $copy @('-Settings')
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq (Join-Path $copy $LauncherName) -and "$ArgumentList" -eq '-Settings' -and -not $WindowStyle }
        Test-AppCommand "`"$copy\Update Windows.exe`" -Unattended" $copy | Should -BeTrue
        Test-AppCommand "powershell.exe -File `"C:\other\update.ps1`"" $copy | Should -BeFalse
    }
    It 'the launcher compiles' {
        $copy = Join-Path $TestTemp 'build'
        New-Item -ItemType Directory -Force "$copy\lib", "$copy\installer" | Out-Null
        Copy-Item "$RepoRoot\VERSION" $copy; Copy-Item "$RepoRoot\lib\app.ico", "$RepoRoot\lib\Colors.csv", "$RepoRoot\lib\Styles.xaml" "$copy\lib"; Copy-Item "$RepoRoot\launcher" $copy -Recurse; Copy-Item "$RepoRoot\installer\Build-Launcher.ps1" "$copy\installer"
        $exe = & "$copy\installer\Build-Launcher.ps1"
        $exe.VersionInfo.FileVersion | Should -Be "$(Get-AppVersion).0"
        $exe.Name | Should -Be $LauncherName
        # Its spinner is as big as the window that comes.
        $size = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe.FullName)).GetType('Launcher').GetMethod('SizeFor', [Reflection.BindingFlags]'NonPublic, Static')
        foreach ($x in @(@('-Window', 'Dashboard'), 1116), @(@('-Window', 'Logs'), 1116), @(@('-Link', 'update-windows:dashboard'), 1116), @(@('-Settings'), 1116), @(@('-Window', 'Run', '-Only', 'winget'), 860), @(@('-Window', 'Doctor'), 860)) {
            $size.Invoke($null, @(, [string[]]$x[0])).Width | Should -Be $x[1] -Because ($x[0] -join ' ')
        }
    }
}
