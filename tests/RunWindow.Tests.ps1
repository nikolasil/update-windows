# The run's window and the command window (lib\RunWindow.ps1), what a run writes for it (lib\Logging.ps1), and
# starting without a terminal (lib\Session.ps1, launcher\).

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    # A window with the buttons Show-RunWindow gives it, without showing it.
    function New-TestRunWindow {
        $ui = New-RunWindow
        foreach ($b in 'DetailsButton', 'StopButton', 'RestartButton', 'ReportButton') { $ui[$b] = Add-UiBarButton $ui $b }
        $ui
    }
    # Waits until $When is true, letting the window's timers work.
    function Wait-Until([scriptblock]$When, [int]$Seconds = 40) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not (& $When) -and $clock.Elapsed.TotalSeconds -lt $Seconds) { Start-Sleep -Milliseconds 100; Update-UiNow }
        & $When
    }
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

Describe 'The run''s window' {
    BeforeAll {
        function New-TestView([object[]]$Steps, [hashtable]$More = @{}) {
            $v = [ordered]@{ Process = 1; Kind = 'run'; Phase = ''; Log = ''; Steps = @($Steps | ForEach-Object { @{ Name = $_[0]; State = $_[1]; Note = $_[2] } }); Done = $false; Outcome = ''; Messages = @(); Report = ''; Restart = $false; Health = $null }
            foreach ($k in $More.Keys) { $v[$k] = $More[$k] }
            ConvertTo-Json $v -Depth 4 | ConvertFrom-Json
        }
    }
    It 'shows the steps while it goes on' {
        $ui = New-TestRunWindow
        Set-RunWindowView $ui (New-TestView @() @{ Phase = 'Looking around...' })
        $ui.Lead.Text | Should -Be 'Looking around...'
        Set-RunWindowView $ui (New-TestView @(@('winget apps', 'OK', '2 updated'), @('npm', 'running', ''), @('WSL', 'waiting', '')))
        $ui.Head.Text | Should -Be 'Updating this PC'
        $ui.Lead.Text | Should -BeLike '1 of 3 steps done. Now: npm*'
        $ui.Progress.Value | Should -Be 1
        $ui.Rows['npm'].Spinner | Should -Not -BeNullOrEmpty
        $ui.Rows['winget apps'].Note.Text | Should -Be '2 updated'
        Set-RunWindowView $ui (New-TestView @(@('winget apps', 'OK', '2 updated'), @('npm', 'FAILED (exit code 1)', ''), @('WSL', 'waiting', '')))
        $ui.Rows['npm'].Spinner | Should -BeNullOrEmpty
        $ui.Rows['npm'].Note.Text | Should -Be 'Failed (exit code 1)'
        $ui.Steps.Children.Count | Should -Be 3
        $ui.Window.Close()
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
        $ui = New-TestRunWindow
        Set-RunWindowView $ui (New-TestView $Steps ($More + @{ Done = $true; Report = 'C:\r.html' }))
        $ui.Head.Text | Should -Be $Head
        $ui.Lead.Text | Should -BeLike $Lead
        "$($ui.Spinner.Visibility) $($ui.StopButton.Visibility) $($ui.ReportButton.Visibility)" | Should -Be 'Collapsed Collapsed Visible'
        "$($ui.RestartButton.Visibility)" | Should -Be $(if ($More.Restart) { 'Visible' } else { 'Collapsed' })
        $ui.Window.Close()
    }
    It 'follows the transcript, without its head and foot' {
        $ui = New-TestRunWindow; $ui.LogStars = 0
        $log = Join-Path $TestTemp 'follow.log'
        $star = '*' * 22; $word = -join [char[]](0x395, 0x3BB)   # a Greek word, cut in the middle of a letter below
        $all = [Text.Encoding]::UTF8.GetBytes("$star`r`nWindows PowerShell transcript start`r`n$star`r`n=== npm ===`r`n$word`r`nlast`r`n$star`r`nend`r`n$star`r`n")
        $cut = [Text.Encoding]::UTF8.GetByteCount("$star`r`nWindows PowerShell transcript start`r`n$star`r`n=== npm ===`r`n") + 1
        [IO.File]::WriteAllBytes($log, [byte[]]$all[0..($cut - 1)])
        Update-RunText $ui $log
        $ui.Text.Text | Should -Be "=== npm ===`r`n"
        [IO.File]::WriteAllBytes($log, $all)
        Update-RunText $ui $log
        $ui.Text.Text | Should -Be "=== npm ===`r`n$word`r`nlast`r`n"
        $ui.Window.Close()
    }
    It 'says so when the run was ended from outside, and shows another run that got in first' {
        $Run.View = $null; Remove-Item (Get-RunViewPath) -ErrorAction SilentlyContinue
        $ui = New-TestRunWindow
        $ui.Worker = [pscustomobject]@{ Id = 4242; HasExited = $true }
        $script:busy = $true
        Mock Test-RunInProgress { $script:busy }
        Update-RunWindow $ui
        $ui.Worker | Should -BeNullOrEmpty     # now following the other one
        $ui.Ended | Should -BeFalse
        $script:busy = $false
        Update-RunWindow $ui
        $ui.Head.Text | Should -Be 'The run ended too early'
        $ui.Window.Close()
    }
    It 'reads how the run is going only when it said something new' {
        $ui = New-TestRunWindow
        Mock Test-RunInProgress { $true }
        $path = Get-RunViewPath
        New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
        $say = { param($State, $Second)
            @{ Process = 1; Kind = 'run'; Phase = ''; Log = ''; Steps = @(@{ Name = 'npm'; State = $State; Note = '' }); Done = $false } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $path -Encoding UTF8
            [IO.File]::SetLastWriteTimeUtc($path, [datetime]::new(2026, 12, 1, 3, 0, $Second)) }
        & $say 'running' 1
        Mock Get-RunView { $script:reads++; Get-Content -LiteralPath (Get-RunViewPath) -Raw | ConvertFrom-Json }
        $script:reads = 0
        1..3 | ForEach-Object { Update-RunWindow $ui }
        $script:reads | Should -Be 1
        & $say 'OK' 2
        Update-RunWindow $ui
        $script:reads | Should -Be 2
        $ui.Progress.Value | Should -Be 1
        $ui.Window.Close()
        Remove-Item -LiteralPath $path
    }
    It 'really follows a hidden run of its own' {
        # A stand-in for update.ps1 that writes like a run does.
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
        $ui = New-TestRunWindow; $ui.LogStars = 0
        $ui.Worker = Start-HiddenRun $copy @('-Only', 'My step')
        Wait-Until { Update-RunWindow $ui; $ui.Ended } | Should -BeTrue
        $ui.Head.Text | Should -Be 'Finished'
        $ui.Rows['My step'].Note.Text | Should -Be 'done it'
        $ui.Text.Text | Should -BeLike '*hello from the step*'
        $ui.Window.Close()
    }
}

Describe 'A command in a window' {
    It 'shows what it prints and whether it went well: <Command>' -ForEach @(
        @{ Command = "Write-Host 'one'; cmd /c 'echo two& echo three 1>&2'; 'four'"; Well = $true; Says = 'one|two|three|four' }
        @{ Command = "cmd /c 'exit 3'"; Well = $false; Says = '(It ended with code 3.)' }
        @{ Command = "Write-Error 'bad luck'; 'after'"; Well = $false; Says = 'bad luck|after' }
        @{ Command = "Write-Host 'OK  ' -NoNewline; Write-Host 'all of it'; 'end'"; Well = $true; Says = 'OK  all of it|end' }
        @{ Command = "throw 'stop'"; Well = $false; Says = 'stop' }
        @{ Command = "`$x = cmd /c 'set /p a= & echo went on'; `$x"; Well = $true; Says = 'went on' }   # a question gets no answer, and doesn't hang
    ) {
        $script:said = ''
        Mock Show-UiWindow { [void](Wait-Until { Update-CommandWindow $Ui; $Ui.Ended }); $script:said = $Ui.Text.Text; $Ui.Window.Close() }
        Show-CommandWindow 'A test' $Command 'About it.' | Should -Be $Well
        @($script:said -split "`r`n" | ForEach-Object Trim | Where-Object { $_ }) -join '|' | Should -Be $Says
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
    It 'tells the launcher when the first window is there' {
        $name = "UpdateWindows-test-$PID"
        $ready = New-Object Threading.EventWaitHandle $false, 'ManualReset', "Local\$name"
        $script:SplashName = $name
        Close-Splash
        $ready.WaitOne(0) | Should -BeTrue
        $script:SplashName | Should -Be ''
        { Close-Splash } | Should -Not -Throw
        $ready.Dispose()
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
