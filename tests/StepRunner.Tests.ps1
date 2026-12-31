# Running a plan's steps side by side in PowerShells of their own (launcher\StepRunner.cs, lib\StepHost.ps1, Invoke-RunPlan).
# The steps here write down when they start and end (Note-Time) and the ids of what they start.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    $Run.Settings.NetworkRetryDelaySeconds = 0
    $Notes = Join-Path $TestTemp 'notes'; New-Item -ItemType Directory -Force $Notes | Out-Null
    # What each fake step has: a time by the clock all processes share, and a program that runs for a while.
    $Tools = @'
function Note([string]$What, $Value = [Diagnostics.Stopwatch]::GetTimestamp()) { [IO.File]::WriteAllText("$Notes\$What", "$Value") }
function Start-App([string]$As) { $p = Start-Process ping.exe -ArgumentList '-n', '90', '127.0.0.1' -WindowStyle Hidden -PassThru; Note $As $p.Id }
'@
    function New-FakeStep([string]$Name, [scriptblock]$Code, [hashtable]$More = @{}) {
        $item = New-PlanItem $Name ([scriptblock]::Create("$Tools`nNote '$Name.start'`n$Code`nNote '$Name.end'")) $More
        $item.Step.Variables = @{ Notes = $Notes }
        $item
    }
    function Get-Noted([string]$What) { $f = Join-Path $Notes $What; if (Test-Path -LiteralPath $f) { [long][IO.File]::ReadAllText($f) } }
    function Test-Overlap([string]$A, [string]$B) { (Get-Noted "$A.start") -lt (Get-Noted "$B.end") -and (Get-Noted "$B.start") -lt (Get-Noted "$A.end") }
    function Test-Alive($Id) { [bool](Get-Process -Id $Id -ErrorAction SilentlyContinue) }
    function Wait-Until([scriptblock]$What, [int]$Seconds = 20) {
        $w = [Diagnostics.Stopwatch]::StartNew()
        while (-not (& $What)) { if ($w.Elapsed.TotalSeconds -gt $Seconds) { return $false }; Start-Sleep -Milliseconds 50 }
        $true
    }
    function Get-Workers([int]$Of = $PID) { @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $Of AND Name = 'powershell.exe'" | Where-Object { $_.CommandLine -like '*StepHost.ps1*' }) }
}
AfterAll { Remove-TestFolder }

Describe 'The order of a plan' {
    BeforeAll {
        $Run.Settings.StepTimeouts = @{ 'Look' = 0.02 }   # less than it waits at its gate
        Invoke-RunPlan @(
            New-FakeStep 'Prepare' { Start-Sleep 3 }
            New-FakeStep 'Look' { Note 'looked'; $go = Wait-StepGate x; Note 'changed'; "go: $go"; Start-Sleep -Milliseconds 300 } @{ Gate = 'Prepare' }
            New-FakeStep 'After' { "$($Results['Broken'])"; $env:RN_TEST } @{ WaitsFor = 'Broken', 'Not there', 'No such step' }
            New-FakeStep 'Broken' { $env:RN_TEST = 'kept'; $env:PATH += ';C:\added'; throw 'no' }
            New-FakeStep 'Not there' { } @{ Requires = 'no-such-tool-xyz' }
            New-FakeStep 'X1' { Start-Sleep -Milliseconds 300 } @{ Locks = @{ x = 'alone' } }
            New-FakeStep 'X2' { Start-Sleep -Milliseconds 300 } @{ Locks = @{ x = 'alone'; y = 'alone' } }
            New-FakeStep 'Y1' { Start-Sleep 2 } @{ Locks = @{ y = 'shared' }; Usual = 9 }
            New-FakeStep 'Y2' { Start-Sleep 2 } @{ Locks = @{ y = 'shared' }; Usual = 9 }
            New-FakeStep 'By itself' { 'only me'; Start-Sleep -Milliseconds 300 } @{ Alone = $true }
        ) 4 6>&1 | Tee-Object -Variable shown | Out-Null
        $Shown = @($shown | ForEach-Object { "$_" })
    }
    AfterAll { $Run.Settings.StepTimeouts = @{}; $env:RN_TEST = $null; $env:PATH = $env:PATH -replace ';C:\\added' }

    It 'runs steps at the same time, but never two with the same lock unless both share it' {
        Test-Overlap 'Y1' 'Y2' | Should -BeTrue
        Test-Overlap 'X1' 'X2' | Should -BeFalse
        Test-Overlap 'X2' 'Y1' | Should -BeFalse
        Test-Overlap 'X2' 'Y2' | Should -BeFalse
    }
    It 'waits for the steps named: a failed one, one left out and one that is not there are done' {
        Get-Noted 'After.start' | Should -BeGreaterThan (Get-Noted 'Broken.start')
        $Run.Skipped['Not there'] | Should -Be 'no-such-tool-xyz is not installed'
        $Run.Results['After'] | Should -Be 'OK'
    }
    It 'shows a step the results so far, and what earlier steps changed in the environment' {
        @($Run.Output['After']) | Should -Be @('FAILED (no)', 'kept')
        $env:RN_TEST | Should -Be 'kept'
        $env:PATH | Should -BeLike '*;C:\added*'
    }
    It 'holds a step at its gate until the PC is prepared and its locks are free, off its time limit' {
        Get-Noted 'looked' | Should -BeLessThan (Get-Noted 'Prepare.end')
        Get-Noted 'changed' | Should -BeGreaterThan (Get-Noted 'Prepare.end')
        $Run.Output['Look'] | Should -Be @('go: True')
        $Run.Results['Look'] | Should -Be 'OK'
        foreach ($x in 'X1', 'X2') { (Get-Noted 'changed') -lt (Get-Noted "$x.end") -and (Get-Noted "$x.start") -lt (Get-Noted 'Look.end') | Should -BeFalse }
        $Run.Minutes['Look'] | Should -Be 0
    }
    It 'runs one that is to run alone next to nothing' {
        foreach ($n in 'Prepare', 'Look', 'After', 'Broken', 'X1', 'X2', 'Y1', 'Y2') { Test-Overlap 'By itself' $n | Should -BeFalse -Because $n }
        $Shown[[array]::IndexOf($Shown, '=== By itself ===') + 1] | Should -Be 'only me'
    }
    It 'records the results in the order of the plan' {
        @($Run.Results.Keys) | Should -Be @('Prepare', 'Look', 'After', 'Broken', 'X1', 'X2', 'Y1', 'Y2', 'By itself')
    }
    It 'leaves no PowerShell behind' { Wait-Until { -not (Get-Workers).Count } | Should -BeTrue }
    It 'ends with a plan whose steps wait for each other' {
        Invoke-RunPlan @((New-FakeStep 'Egg' { } @{ WaitsFor = 'Hen' }), (New-FakeStep 'Hen' { Wait-StepGate } @{ WaitsFor = 'Egg'; Gate = 'Hen' })) 2 6>&1 | Out-Null
        $Run.Results['Egg'], $Run.Results['Hen'] | Should -Be @('OK', 'OK')
        Get-Noted 'Egg.start' | Should -BeLessThan (Get-Noted 'Hen.start')
    }
}

Describe 'Gates and locks' {
    It 'never opens a gate early, whatever locks the steps hold, and never waits for ever' {
        # Two that look and hold what the other wants, and a preparation that needs what one of them holds.
        Invoke-RunPlan @(
            New-FakeStep 'P' { } @{ Locks = @{ a = 'alone' } }
            New-FakeStep 'A' { Wait-StepGate b; Note 'A.on'; Start-Sleep -Milliseconds 200 } @{ Gate = 'P'; Locks = @{ a = 'alone' }; Usual = 9 }
            New-FakeStep 'B' { Wait-StepGate a; Note 'B.on'; Start-Sleep -Milliseconds 200 } @{ Gate = 'P'; Locks = @{ b = 'alone' }; Usual = 9 }
        ) 2 6>&1 | Out-Null
        foreach ($n in 'P', 'A', 'B') { $Run.Results[$n] | Should -Be 'OK' }
        foreach ($n in 'A', 'B') { Get-Noted "$n.on" | Should -BeGreaterThan (Get-Noted 'P.start') }
        (Get-Noted 'A.on') -lt (Get-Noted 'B.end') -and (Get-Noted 'B.on') -lt (Get-Noted 'A.end') | Should -BeFalse
    }
    It 'keeps the locks of a step at its gate from others that can wait' {
        Invoke-RunPlan @(
            New-FakeStep 'Slow P' { Start-Sleep 2 }
            New-FakeStep 'Holds' { Wait-StepGate; Start-Sleep -Milliseconds 200 } @{ Gate = 'Slow P'; Locks = @{ a = 'alone' }; Usual = 9 }
            New-FakeStep 'Wants' { } @{ Locks = @{ a = 'alone' } }
        ) 3 6>&1 | Out-Null
        Get-Noted 'Wants.start' | Should -BeGreaterThan (Get-Noted 'Holds.end')
    }
    It 'takes no slot at the gate' {
        Invoke-RunPlan @(
            New-FakeStep 'G1' { Wait-StepGate } @{ Gate = 'Late P'; Usual = 9 }
            New-FakeStep 'G2' { Wait-StepGate } @{ Gate = 'Late P'; Usual = 9 }
            New-FakeStep 'Late P' { }
        ) 2 6>&1 | Out-Null
        Get-Noted 'Late P.end' | Should -BeLessThan (Get-Noted 'G1.end')
        $Run.Results['G2'] | Should -Be 'OK'
    }
}

Describe 'A step that failed on the network' {
    It 'is tried again before the steps that wait for it, which see its last result' {
        $flaky = { $n = 1 + [int](Get-Content "$Notes\$Me.count" -ErrorAction SilentlyContinue); Set-Content "$Notes\$Me.count" $n; if ($n -le $Fails) { throw 'getaddrinfo ENOTFOUND example.org' } }
        Invoke-RunPlan @(
            New-PlanItem 'Net' $flaky @{ Variables = @{ Notes = $Notes; Me = 'net'; Fails = 1 }; Locks = @{ a = 'alone' } }
            New-PlanItem 'Down' $flaky @{ Variables = @{ Notes = $Notes; Me = 'down'; Fails = 9 } }
            New-PlanItem 'Then' { "$($Results['Net'])/$($Results['Down'])" } @{ WaitsFor = 'Net', 'Down' }
        ) 3 6>&1 | Out-Null
        $Run.Output['Then'] | Should -Be @('OK/FAILED (getaddrinfo ENOTFOUND example.org)')
        $Run.Notes['Net'] | Should -Be '(worked on the second try)'
        Get-Content "$Notes\down.count" | Should -Be 2
    }
    It 'is not tried again when the run is stopped meanwhile' {
        $Run.Settings.NetworkRetryDelaySeconds = 60
        try {
            Invoke-RunPlan @(New-PlanItem 'Net stop' { New-Item "$LogRoot\state\stop-requested" -Force | Out-Null; throw 'getaddrinfo ENOTFOUND x' }
                             New-PlanItem 'Net then' { } @{ WaitsFor = 'Net stop' }) 2 6>&1 | Out-Null
        } finally { Clear-RunProgress; $Run.Settings.NetworkRetryDelaySeconds = 0 }
        $Run.Results['Net stop'] | Should -Be 'FAILED (getaddrinfo ENOTFOUND x)'
        $Run.Skipped['Net then'] | Should -Be 'stopped by you'
    }
}

Describe 'What a step gets' {
    It 'gives way to other programs in a run that takes it easy' {
        $Run.Gentle = $true
        try { Invoke-RunPlan @(New-PlanItem 'Easy' { "$((Get-Process -Id $PID).PriorityClass)"; Wait-StepGate } @{ Internal = $true; Requires = 'no-such-tool-xyz' }) 2 6>&1 | Out-Null } finally { $Run.Gentle = $false }
        $Run.Output['Easy'] | Should -Be @('BelowNormal', 'True')
    }
    It 'has its variables as they are' {
        $vars = @{ List = 1, 'two', $null; Map = [ordered]@{ z = 1; a = @{ Deep = @('x') } }; Version = [version]'1.2.3'; Half = 0.5; Day = [datetime]'2026-12-31'
                   Block = { 'from a block' }; Thing = [pscustomobject]@{ Name = 'thing' }; Nothing = $null; Wrapped = (Write-Output 'text') }
        Invoke-RunPlan @(New-PlanItem 'Variables' {
            "$($List -contains 'two') $($List.Count) $($List -is [array])"
            "$($Map.Keys -join ',') $($Map.a.DEEP -is [array])"
            "$($Version -gt [version]'1.2') $($Half * 2) $($Day.Year) $(& $Block) $($Thing.Name) $($null -eq $Nothing) $($Wrapped.GetType().Name)"
            "$($Settings -is [hashtable]) $($Settings.settings -eq $null) $($Settings.STEPTIMEOUTS.GetType().Name) $(Test-Path $LogRoot)"
            "$([Threading.Thread]::CurrentThread.GetApartmentState())"
        } @{ Variables = $vars }) 2 6>&1 | Out-Null
        $Run.Output['Variables'] | Should -Be @('True 3 True', 'z,a True', 'True 1 2026 from a block thing True String', 'True True Hashtable True', 'STA')
    }
    It 'reads what programs print as in the run itself, and has no one to answer a question' {
        Invoke-RunPlan @(New-PlanItem 'Letters' { [Console]::OutputEncoding.CodePage; [Console]::OutputEncoding = [Text.Encoding]::UTF8; cmd /c 'set /p x=Sure?'; $global:LASTEXITCODE = 0 }
                         New-PlanItem 'Later' { [Console]::OutputEncoding.CodePage } @{ WaitsFor = 'Letters' }) 2 6>&1 | Out-Null
        $Run.Output['Letters'][0] | Should -Be "$([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)"
        $Run.Output['Letters'][1] | Should -BeLike 'Sure[?]*'
        $Run.Output['Later'] | Should -Be @($Run.Output['Letters'][0])
    }
    It 'may print a lot: the log has it all, and the run keeps the ends and the warnings' {
        Invoke-RunPlan @(New-PlanItem 'Loud' { $text = 'x' * 200; foreach ($i in 1..12000) { if ($i -eq 3000) { 'WARNING: in the middle' }; "$i $text" }; Set-StepNote 'all said' }) 2 6>&1 | Out-Null
        $Run.Results['Loud'] | Should -Be 'OK (warnings)'
        $Run.Notes['Loud'] | Should -Be 'all said'
        $Run.Output['Loud'][-1] | Should -BeLike '12000 x*'
        @([IO.File]::ReadAllLines((Get-LogFile 'Loud')) -like '* xxx*').Count | Should -Be 12000
    }
}

Describe 'A step that ends badly' {
    It 'ends only what a step started that ran out of time' {
        $Run.Settings.StepTimeouts = @{ 'Hang' = 0.03 }
        try {
            Invoke-RunPlan @((New-FakeStep 'Hang' { Start-App 'hang.app'; ping.exe -n 90 127.0.0.1 })
                             (New-FakeStep 'Beside' { ping.exe -n 7 127.0.0.1 | Out-Null; "exit code $LASTEXITCODE" })) 2 6>&1 | Out-Null
        } finally { $Run.Settings.StepTimeouts = @{} }
        $Run.Results['Hang'] | Should -Be 'FAILED (timed out after 0.03 min)'
        $Run.Output['Hang'] -join ' ' | Should -Match '127\.0\.0\.1'   # what it said before
        Test-Alive (Get-Noted 'hang.app') | Should -BeFalse
        $Run.Results['Beside'] | Should -Be 'OK'
        $Run.Output['Beside'] | Should -Be @('exit code 0')
    }
    It 'goes on when the process of a step is ended from outside' {
        Invoke-RunPlan @((New-FakeStep 'Killed' { 'before'; Start-Sleep -Milliseconds 300; Stop-Process -Id $PID -Force }), (New-FakeStep 'Next' { 'fine' } @{ WaitsFor = 'Killed' })) 2 6>&1 | Out-Null
        $Run.Results['Killed'] | Should -BeLike 'FAILED (its PowerShell ended unexpectedly, exit code *)'
        $Run.Output['Killed'][0] | Should -Be 'before'
        $Run.Results['Next'] | Should -Be 'OK'
    }
    It 'keeps the apps that steps started, also when a later step is stopped' {
        $Run.Settings.StepTimeouts = @{ 'Later hang' = 0.02 }
        try { Invoke-RunPlan @((New-FakeStep 'Installs' { Start-App 'app' }), (New-FakeStep 'Later hang' { Start-Sleep 60 } @{ WaitsFor = 'Installs' })) 2 6>&1 | Out-Null }
        finally { $Run.Settings.StepTimeouts = @{} }
        $Run.Results['Later hang'] | Should -BeLike 'FAILED (timed out*'
        $id = Get-Noted 'app'
        try { Test-Alive $id | Should -BeTrue } finally { Stop-Process -Id $id -Force }
    }
}

Describe 'Stopping' {
    It 'ends all that runs, starts nothing more, and sends a step at its gate home' {
        try {
            Invoke-RunPlan @(
                New-FakeStep 'Asks' { ping.exe -n 3 127.0.0.1 | Out-Null; New-Item "$LogRoot\state\stop-requested" -Force | Out-Null; Start-Sleep 60 }
                New-FakeStep 'Works' { Start-App 'works.app'; Start-Sleep 60 }
                New-FakeStep 'Waits' { $go = Wait-StepGate; Note 'told' ([int]$go) } @{ Gate = 'Works' }
                New-FakeStep 'Not begun' { } @{ WaitsFor = 'Works' }
            ) 3 6>&1 | Out-Null
        } finally { Clear-RunProgress }
        foreach ($n in 'Asks', 'Works', 'Waits') { $Run.Results[$n] | Should -Be 'FAILED (stopped by you)' -Because $n }
        $Run.Skipped['Not begun'] | Should -Be 'stopped by you'
        Get-Noted 'told' | Should -Be 0
        Test-Alive (Get-Noted 'works.app') | Should -BeFalse
        Wait-Until { -not (Get-Workers).Count } | Should -BeTrue
    }
    It 'ends them too when the run is broken off (Ctrl+C)' {
        $ps = [powershell]::Create()
        try {
            [void]$ps.AddScript({
                param($Tests, $Notes)
                . "$Tests\TestSetup.ps1"
                try { Invoke-RunPlan @(New-PlanItem 'Long' { [IO.File]::WriteAllText("$Notes\long", $PID); Start-Sleep 90 } @{ Variables = @{ Notes = $Notes } }) 2 }
                finally { Remove-TestFolder }
            }.ToString()).AddArgument($PSScriptRoot).AddArgument($Notes)
            $going = $ps.BeginInvoke()
            Wait-Until { (Get-Noted 'long') -or $going.IsCompleted } 60 | Should -BeTrue
            $ps.Stop()
        } finally { $ps.Dispose() }
        Wait-Until { -not (Test-Alive (Get-Noted 'long')) } 10 | Should -BeTrue
    }
    It 'leaves no PowerShell behind when the run itself is ended, but lets a program finish' {
        $script = Join-Path $TestTemp 'parent.ps1'
        Set-Content $script @"
. '$PSScriptRoot\TestSetup.ps1'
Invoke-RunPlan @((New-PlanItem 'Sleeps' { [IO.File]::WriteAllText('$Notes\sleeps', `$PID); Start-Sleep 90 })
                 (New-PlanItem 'Installs' { `$app = Start-Process ping.exe -ArgumentList '-n 90 127.0.0.1' -WindowStyle Hidden -PassThru; [IO.File]::WriteAllText('$Notes\open app', `$app.Id); [IO.File]::WriteAllText('$Notes\installs', `$PID); cmd /c "ping -n 6 127.0.0.1 >nul & echo 1 >""$Notes\finished"""; Start-Sleep 2; [IO.File]::WriteAllText('$Notes\went on', '1'); Start-Sleep 60 })) 2
"@
        $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$script`"" -WindowStyle Hidden -PassThru
        try {
            Wait-Until { (Get-Noted 'sleeps') -and (Get-Noted 'installs') } 60 | Should -BeTrue
        } finally { $p.Kill(); $p.WaitForExit() }
        Wait-Until { -not (Test-Alive (Get-Noted 'sleeps')) } 4 | Should -BeTrue
        Test-Alive (Get-Noted 'installs') | Should -BeTrue
        # The app that the step opened stays open, and doesn't keep the step going.
        Wait-Until { -not (Test-Alive (Get-Noted 'installs')) } | Should -BeTrue
        Test-Alive (Get-Noted 'open app') | Should -BeTrue
        Stop-Process -Id (Get-Noted 'open app') -Force
        Test-Path "$Notes\finished" | Should -BeTrue
        Test-Path "$Notes\went on" | Should -BeFalse
        Get-ChildItem ([IO.Path]::GetTempPath()) -Filter "update-windows-tests-$($p.Id)-*" | Remove-Item -Recurse -Force
    }
}

Describe 'When something odd happens' {
    BeforeAll {
        $RealRunner = ${function:New-StepRunner}
        $StepRunnerField = { param($Runner, $Name) $Runner.GetType().GetField($Name, [Reflection.BindingFlags]'Instance, NonPublic').GetValue($Runner) }
    }
    It 'replaces a PowerShell that does not get ready for another step' {
        $StepHelpersPath = Join-Path $TestTemp 'hangs the second time.ps1'
        Set-Content $StepHelpersPath "`$f = '$Notes\ready ' + `$PID; if (Test-Path `$f) { Start-Sleep 600 } else { Set-Content `$f 1 }"
        Mock New-StepRunner { $r = & $RealRunner $Plan $Slots; $r.StartSeconds = 6; $r }
        Invoke-RunPlan @((New-FakeStep 'R1' { }), (New-FakeStep 'R2' { } @{ WaitsFor = 'R1' }), (New-FakeStep 'R3' { 'came' } @{ WaitsFor = 'R2' })) 2 6>&1 | Out-Null
        $Run.Output['R3'] | Should -Be @('came')
        Wait-Until { -not (Get-Workers).Count } | Should -BeTrue
    }
    It 'ends a step whose PATH gets longer than Windows allows' {
        $was = $env:PATH; $Run.Settings.StepTimeouts = @{ 'Long 1' = 0.1; 'Long 2' = 0.1 }
        $code = { $env:PATH += ';' + (@(foreach ($i in 1..200) { "C:\$Me$i" + 'x' * 90 }) -join ';'); Start-Sleep 1; 'done' }
        try { Invoke-RunPlan @((New-PlanItem 'Long 1' $code @{ Variables = @{ Me = 'a' } }), (New-PlanItem 'Long 2' $code @{ Variables = @{ Me = 'b' } })) 2 6>&1 | Out-Null }
        finally { $env:PATH = $was; $Run.Settings.StepTimeouts = @{} }
        $Run.Results['Long 1'], $Run.Results['Long 2'] | Should -Be @('OK', 'OK')
    }
    It 'loses at most the step whose variables cannot be sent' {
        $odd = New-Object Collections.Specialized.OrderedDictionary; $odd.Add('a', 1); $odd.Add('A', 2)
        Invoke-RunPlan @((New-PlanItem 'Odd' { 'ran' } @{ Variables = @{ Odd = $odd } }), (New-PlanItem 'Even' { 'ran' })) 2 6>&1 | Out-Null
        $Run.Results.Contains('Odd') | Should -BeTrue
        $Run.Output['Even'] | Should -Be @('ran')
    }
    It 'runs two steps of one name one after another' {
        Invoke-RunPlan @((New-PlanItem 'Twin' { "$PID" }), (New-PlanItem 'Twin' { "$PID" })) 2 6>&1 | Out-Null
        $Run.Output['Twin'] | Should -Be @("$PID")
    }
    It 'does not count the time the PC slept with its clock going on' {
        Mock New-StepRunner { $r = & $RealRunner $Plan $Slots; $r.StillSeconds = 2; $script:sleeper = $r; $r }
        $Run.Settings.StepTimeouts = @{ 'Sleeper' = 0.09 }
        try {
            Invoke-RunPlan @((New-PlanItem 'Sleeper' { Start-Sleep 7 }), (New-PlanItem 'Short' { Start-Sleep 1 }), (New-PlanItem 'Wakes' { } @{ WaitsFor = 'Short' })) 3 {
                param($s)
                if ($s.Name -ne 'Wakes') { return }
                $sync = & $StepRunnerField $script:sleeper 'sync'
                [Threading.Monitor]::Enter($sync); try { Start-Sleep 4 } finally { [Threading.Monitor]::Exit($sync) }   # nothing here goes on
            } 6>&1 | Out-Null
        } finally { $Run.Settings.StepTimeouts = @{} }
        $Run.Results['Sleeper'] | Should -Be 'OK'
    }
    It 'leaves no PowerShell behind when it ends as it begins' {
        foreach ($i in 1..5) { $r = New-StepRunner @(New-PlanItem 'Early' { }) 4; $r.Begin(); $r.Dispose() }
        Start-Sleep 3
        Wait-Until { -not (Get-Workers).Count } 10 | Should -BeTrue
    }
}

Describe 'One after another' {
    It 'runs them in the order of the file in this process with one at a time' {
        $started = New-Object System.Collections.ArrayList
        Invoke-RunPlan @((New-PlanItem 'O1' { $PID } @{ WaitsFor = 'O2'; Usual = 1 }), (New-PlanItem 'O-' { } @{ Requires = 'no-such-tool-xyz' }), (New-PlanItem 'O2' { $PID; Wait-StepGate x } @{ Usual = 9 })) 1 { param($s) [void]$started.Add($s.Name) } 6>&1 | Out-Null
        @($started) | Should -Be @('O1', 'O2')
        $Run.Output['O1'] | Should -Be @("$PID")
        $Run.Output['O2'] | Should -Be @("$PID", 'True')
        $Run.Skipped['O-'] | Should -Be 'no-such-tool-xyz is not installed'
    }
    It 'does the same when no other PowerShell can be started, and says so' {
        $StepHostPath = Join-Path $TestTemp 'no such file.ps1'
        $started = New-Object System.Collections.ArrayList
        $said = @(Invoke-RunPlan @((New-PlanItem 'B1' { $PID }), (New-PlanItem 'B2' { $PID })) 2 { param($s) [void]$started.Add($s.Name) } 6>&1 | ForEach-Object { "$_" })
        @($started | Sort-Object) | Should -Be @('B1', 'B2')
        $Run.Output['B1'], $Run.Output['B2'] | Should -Be @("$PID", "$PID")
        $said -like "The steps can't run in PowerShells of their own*one after another now." | Should -HaveCount 1
    }
    It 'goes on by itself when that starts to fail halfway, also with a step at its gate' {
        $own = Join-Path $TestTemp 'own host'; New-Item -ItemType Directory $own | Out-Null
        Copy-Item "$RepoRoot\lib\StepHost.ps1", "$RepoRoot\lib\Paths.ps1" $own
        $StepHostPath = Join-Path $own 'StepHost.ps1'
        Invoke-RunPlan @(
            New-FakeStep 'Looks' { Remove-Item "$Notes\..\own host\StepHost.ps1" -ErrorAction SilentlyContinue; Note 'removed'; Wait-StepGate; $PID } @{ Gate = 'Dies', 'Rest'; Usual = 9 }
            New-FakeStep 'Dies' { while (-not (Test-Path "$Notes\removed")) { Start-Sleep -Milliseconds 50 }; Start-Sleep 1; Stop-Process -Id $PID -Force }
            New-FakeStep 'Rest' { $PID } @{ WaitsFor = 'Dies' }
        ) 2 6>&1 | Out-Null
        $Run.Results['Dies'] | Should -BeLike 'FAILED (its PowerShell ended*'
        $Run.Output['Rest'] | Should -Be @("$PID")
        $Run.Output['Looks'] | Should -Be @('True', "$PID")
    }
    It 'also when the code for it is missing' {
        Mock Get-StepRunnerCode { throw 'no code' }
        $script:stepRunnerCode = $null
        @(Invoke-RunPlan @(New-PlanItem 'C1' { $PID }) 2 6>&1 | ForEach-Object { "$_" }) -like '*one after another: no code' | Should -HaveCount 1
        $Run.Output['C1'] | Should -Be @("$PID")
    }
}
