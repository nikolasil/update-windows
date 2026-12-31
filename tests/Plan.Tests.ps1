# Which steps wait for which (lib\Plan.ps1), and update.ps1 from its start to its end with stand-ins for all that touches the PC.

BeforeAll {
    . (Join-Path $PSScriptRoot 'TestSetup.ps1')
    function Get-Entry($Plan, [string]$Name) { @($Plan | Where-Object { $_.Name -eq $Name })[0] }
    # Everything that is surely done when $Name starts.
    function Get-DoneBefore($Plan, [string]$Name) {
        $seen = @{}; $look = New-Object 'System.Collections.Generic.Queue[string]'; $look.Enqueue($Name)
        while ($look.Count) { foreach ($w in (Get-Entry $Plan $look.Dequeue()).WaitsFor) { if (-not $seen[$w]) { $seen[$w] = $true; $look.Enqueue($w) } } }
        [string[]]$seen.Keys
    }
    # The real steps, with every extra one, and the lists of apps. Two Pythons, whatever this PC has.
    function Get-RealSteps([switch]$Extra) {
        Mock Get-Pythons { [ordered]@{ '3.15' = 'C:\p15\python.exe'; '3.12' = 'C:\p12\python.exe' } }
        $steps = @(Get-StepDefinitions (Join-Path $RepoRoot 'steps'))
        if ($Extra) { $at = [array]::IndexOf(@($steps | ForEach-Object Name), 'Security status'); $steps = $steps[0..($at - 1)] + @(& $KnownToolsPath | ForEach-Object { ConvertTo-ExtraStep $_ }) + $steps[$at..($steps.Count - 1)] }
        Add-AppListSteps $steps 'C:\lists'
    }
}
AfterAll { Remove-TestFolder }

Describe 'The plan of a run' {
    BeforeEach { $Run.StepProblems = @() }
    It 'has each phase wait for the ones before it, and Anytime only for After' {
        $plan = Get-RunPlan @(
            @{ Name = 'point'; Phase = 'prepare' }, @{ Name = 'wu'; Phase = 'update'; Anytime = $true; Locks = 'wua' }, @{ Name = 'apps'; Phase = 'update'; Locks = 'msi', 'disk:shared' }
            @{ Name = 'tool (1)'; Phase = 'update'; After = 'apps', 'not there' }, @{ Name = 'look'; Phase = 'check' }, @{ Name = 'files'; Phase = 'check'; Anytime = $true; After = 'tool (*' }
            @{ Name = 'clean'; Phase = 'last' }, @{ Name = 'list'; Phase = 'last' }) @{ apps = 2.5 }
        @($plan | ForEach-Object Name) | Should -Be @('point', 'wu', 'apps', 'tool (1)', 'look', 'files', 'clean', 'list')
        (Get-Entry $plan 'point').WaitsFor | Should -BeNullOrEmpty
        (Get-Entry $plan 'wu').WaitsFor | Should -BeNullOrEmpty
        (Get-Entry $plan 'wu').Gate | Should -Be @('point')
        (Get-Entry $plan 'apps').WaitsFor | Should -Be @('point')
        (Get-Entry $plan 'apps').Gate | Should -BeNullOrEmpty
        (Get-Entry $plan 'tool (1)').WaitsFor | Should -Be @('point', 'apps')
        (Get-Entry $plan 'look').WaitsFor | Should -Be @('point', 'wu', 'apps', 'tool (1)')
        (Get-Entry $plan 'files').WaitsFor | Should -Be @('tool (1)')
        (Get-Entry $plan 'clean').WaitsFor | Should -Be @('point', 'wu', 'apps', 'tool (1)', 'look', 'files')
        (Get-Entry $plan 'list').WaitsFor | Should -Not -Contain 'clean'
        $locks = (Get-Entry $plan 'apps').Locks
        "$($locks.msi) $($locks.disk) $((Get-Entry $plan 'apps').Usual) $((Get-Entry $plan 'wu').Usual)" | Should -Be 'alone shared 2.5 0'
        @($plan | Where-Object { $_.Alone }).Count | Should -Be 0
        $Run.StepProblems.Count | Should -Be 0
    }
    It 'has a step without a phase run alone, after all before it and before all after it' {
        $plan = Get-RunPlan @(@{ Name = 'a'; Phase = 'prepare' }, @{ Name = 'b'; Phase = 'check'; Anytime = $true; After = 'late' }, @{ Name = 'mine' }, @{ Name = 'also mine' }, @{ Name = 'late'; Phase = 'update' }, @{ Name = 'any'; Phase = 'check'; Anytime = $true })
        (Get-Entry $plan 'mine').Alone | Should -BeTrue
        (Get-Entry $plan 'mine').WaitsFor | Should -Be @('a', 'b')
        (Get-Entry $plan 'also mine').WaitsFor | Should -Be @('mine')
        (Get-Entry $plan 'b').WaitsFor | Should -BeNullOrEmpty   # the one it asks for can only come later
        (Get-Entry $plan 'late').WaitsFor | Should -Be @('also mine')
        (Get-Entry $plan 'any').WaitsFor | Should -Be @('also mine')
    }
    It 'takes Parallel, from before there were phases, for a check' {
        $plan = Get-RunPlan @(@{ Name = 'u'; Phase = 'update' }, @{ Name = 'mine'; Parallel = $true })
        (Get-Entry $plan 'mine').Alone | Should -BeFalse
        (Get-Entry $plan 'mine').WaitsFor | Should -Be @('u')
    }
    It 'goes back to one after another when steps wait for each other, and says so' {
        Mock Write-Host { }
        $plan = Get-RunPlan @(@{ Name = 'a'; Phase = 'update' }, @{ Name = 'x'; Phase = 'update'; After = 'y' }, @{ Name = 'y'; Phase = 'update'; After = 'x' })
        @($plan | ForEach-Object { "$($_.Name)<$($_.WaitsFor)$(if ($_.Alone) { '!' })" }) | Should -Be @('a<!', 'x<a!', 'y<x!')
        $Run.StepProblems | Should -BeLike 'These steps wait for each other: x, y.*one after another.'
    }
    It 'sees a circle through a gate too' {
        Mock Write-Host { }
        $plan = Get-RunPlan @(@{ Name = 'wu'; Phase = 'update'; Anytime = $true }, @{ Name = 'p'; Phase = 'prepare'; After = 'wu' })
        @($plan | Where-Object { $_.Alone }).Count | Should -Be 2
    }
    It 'runs a step with an unknown phase alone, and says so' {
        Mock Write-Host { }
        @(Get-RunPlan @(, @{ Name = 'a'; Phase = 'sometime' }))[0].Alone | Should -BeTrue
        $Run.StepProblems | Should -BeLike "a: its Phase 'sometime' isn't one of*"
    }
}

Describe 'The plan of the real steps' {
    BeforeAll { $real = @(Get-RealSteps); $plan = @(Get-RunPlan $real); $all = @(Get-RealSteps -Extra); $allPlan = @(Get-RunPlan $all); $prepare = 'What is installed, before', 'Restore point', 'Driver backup' }
    It 'has a phase for every step, extra ones too, and no circle' {
        @($real | Where-Object { -not $_.Phase -and $_.Name -ne 'Self-update' } | ForEach-Object Name) | Should -BeNullOrEmpty
        @($all | Where-Object { $_.Extra -and ($_.Phase -ne 'update' -or -not $_.After) } | ForEach-Object Name) | Should -BeNullOrEmpty
        Get-PlanCircle $allPlan | Should -BeNullOrEmpty
        @($allPlan | Where-Object { $_.Alone } | ForEach-Object Name) | Should -Be @('Self-update')   # (this copy isn't an installed one)
        $allPlan.Count | Should -Be $all.Count
    }
    It 'only waits for steps that there are' {
        $names = @($all | ForEach-Object Name)
        foreach ($s in $all) { foreach ($a in @($s.After | Where-Object { $_ })) { @($names | Where-Object { $_ -eq $a -or $_ -like $a }).Count | Should -BeGreaterThan 0 -Because "$($s.Name) waits for $a" } }
        $known = 'msi', 'winget', 'wua', 'servicing', 'pip', 'dotnet', 'disk', 'network'
        foreach ($p in $allPlan) { foreach ($l in $p.Locks.Keys) { $known | Should -Contain $l -Because $p.Name } }
    }
    It 'changes nothing before the restore point, the driver backup and the list of apps' {
        foreach ($p in @($allPlan | Where-Object { $_.Phase -eq 'update' })) {
            $before = if ($p.Gate.Count) { $p.Gate } else { Get-DoneBefore $allPlan $p.Name }
            foreach ($x in $prepare) { $before | Should -Contain $x -Because "$($p.Name) changes something" }
        }
        foreach ($n in 'Browsers', 'Old driver versions', 'System file check', 'Disk cleanup') { foreach ($x in $prepare) { Get-DoneBefore $allPlan $n | Should -Contain $x -Because $n } }
        @($allPlan | Where-Object { $_.Gate.Count } | ForEach-Object Name) | Should -Be @('Windows Update')
        (Get-Entry $plan 'Windows Update').WaitsFor | Should -Be @('Self-update')
    }
    It 'starts nothing beside the driver backup that needs what it needs' {
        foreach ($p in @($allPlan | Where-Object { $prepare -notcontains $_.Name -and @(Get-DoneBefore $allPlan $_.Name) -notcontains 'Driver backup' })) {
            @($p.Locks.Keys | Where-Object { $_ -in 'servicing', 'disk' -and $p.Locks[$_] -eq 'alone' }) | Should -BeNullOrEmpty -Because $p.Name
        }
    }
    It 'installs one thing at a time' {
        foreach ($n in 'winget apps', 'Microsoft Store apps', 'Chocolatey packages', 'WSL', 'Node.js', 'Browsers') { (Get-Entry $plan $n).Locks.msi | Should -Be 'alone' -Because $n }
        foreach ($n in 'Windows Update', 'Defender definitions', 'Optional updates', 'System file check') { (Get-Entry $plan $n).Locks.wua | Should -Be 'alone' -Because $n }
        foreach ($n in 'Driver backup', 'Old driver versions', 'System file check', 'Windows features', 'Disk cleanup') { (Get-Entry $plan $n).Locks.servicing | Should -Be 'alone' -Because $n }
        foreach ($n in 'Disk space report', 'Duplicate files', 'Defender scan', 'Disk cleanup') { (Get-Entry $plan $n).Locks.disk | Should -Be 'alone' -Because $n }
        foreach ($p in @($plan | Where-Object { $_.Name -like 'pip (*' })) { $p.Locks.pip | Should -Be 'alone' }
    }
    It 'has <Step> wait for <For>' -ForEach @(
        @{ Step = 'npm global packages'; For = 'winget apps', 'Chocolatey packages', 'Node.js' }, @{ Step = 'pip (Python 3.12)'; For = 'winget apps', 'Chocolatey packages', 'Node.js', 'Microsoft Store apps' }
        @{ Step = 'VS Code extensions'; For = 'winget apps', 'Chocolatey packages', 'Node.js' }, @{ Step = 'GitHub CLI extensions'; For = 'winget apps', 'Chocolatey packages', 'Node.js' }
        @{ Step = '.NET tools'; For = 'winget apps', 'Chocolatey packages', 'Node.js' }, @{ Step = 'Flutter'; For = 'winget apps', 'Chocolatey packages', 'Node.js' }, @{ Step = 'Docker cleanup'; For = 'winget apps', 'WSL' }
        @{ Step = 'Defender definitions'; For = 'Windows Update' }, @{ Step = 'Optional updates'; For = 'Windows Update' }, @{ Step = 'Old driver versions'; For = 'Driver backup', 'Windows Update' }
        @{ Step = 'Store apps, second look'; For = 'Microsoft Store apps', 'Windows Update', 'Flutter' }, @{ Step = 'What is installed, after'; For = 'Browsers', 'Store apps, second look', 'winget apps' }
    ) { foreach ($x in $For) { Get-DoneBefore $plan $Step | Should -Contain $x } }
    It 'has the checks that updates change wait for all updates' {
        $updates = @($allPlan | Where-Object { $_.Phase -eq 'update' } | ForEach-Object Name)
        foreach ($n in 'Windows status', 'Security status', 'Startup apps', 'Scheduled tasks and services', 'Browsers', 'Unused apps', 'Leftovers of uninstalled apps', 'Network', 'Temperatures', 'Disk space report') {
            foreach ($u in $updates) { (Get-Entry $allPlan $n).WaitsFor | Should -Contain $u -Because $n }
        }
    }
    It 'replaces nothing that an extra step is using' {
        foreach ($x in @('Yarn global packages', 'mise'), @('Composer', 'mise'), @('Android SDK', 'mise'), @('Ruby gems', 'MSYS2 packages'), @('Cargo apps', 'MSYS2 packages'), @('pipx apps', 'Conda'), @('Poetry', 'Conda')) {
            $before = @(Get-DoneBefore $allPlan $x[0]) -contains $x[1] -or @(Get-DoneBefore $allPlan $x[1]) -contains $x[0]
            $before | Should -BeTrue -Because "$($x[0]) runs on what $($x[1]) replaces"
        }
        foreach ($n in '.NET tools', 'PowerShell 7 modules') { (Get-Entry $allPlan $n).Locks.msi | Should -Be 'alone' -Because "Windows Update replaces what $n runs on" }
    }
    It 'looks after what changes the answer' {
        foreach ($x in 'Dell', 'Lenovo', 'HP') { Get-DoneBefore $allPlan 'Optional updates' | Should -Contain "$x drivers and BIOS" }
        Get-DoneBefore $allPlan 'Windows status' | Should -Contain 'System file check'
        # Pings beside a download say nothing; Self-update downloads in an installed copy.
        (Get-Entry $plan 'Self-update').Locks.network | Should -Be 'shared'
    }
    It 'cleans up last, after the disk was measured' {
        $rest = @($allPlan | Where-Object { $_.Name -notin 'Disk cleanup', 'What is installed, after' } | ForEach-Object Name)
        foreach ($n in 'Disk cleanup', 'What is installed, after') { @(Compare-Object $rest @(Get-DoneBefore $allPlan $n)).Count | Should -Be 0 -Because $n }
    }
    It 'keeps a step of yours alone wherever it is (number <Number>)' -ForEach @(@{ Number = 0 }, @{ Number = 12 }, @{ Number = 35 }, @{ Number = 145 }, @{ Number = 870 }, @{ Number = 950 }) {
        $steps = @(@($AllSteps) + @{ Name = 'Mine'; File = '{0:000}-mine.ps1' -f $Number } | Sort-Object { [int]"$($_.File)".Substring(0, 3) }, { [array]::IndexOf($AllSteps, $_) })
        $p = @(Get-RunPlan (Add-AppListSteps $steps 'C:\lists'))
        $names = @($p | ForEach-Object Name); $at = [array]::IndexOf($names, 'Mine')
        Get-PlanCircle $p | Should -BeNullOrEmpty
        (Get-Entry $p 'Mine').Alone | Should -BeTrue
        Get-DoneBefore $p 'Mine' | Sort-Object | Should -Be ($names[0..($at - 1)] | Sort-Object)
        foreach ($n in $names[($at + 1)..($names.Count - 1)]) { Get-DoneBefore $p $n | Should -Contain 'Mine' -Because $n }
        foreach ($x in @($p | Where-Object { $_.Gate.Count })) { foreach ($g in $x.Gate) { Get-DoneBefore $p $g | Should -Not -Contain $x.Name } }
        $names[0..1] | Should -Contain 'What is installed, before'
    }
}

Describe 'How long a run takes' {
    It 'works out the times with locks, a gate and places' {
        $plan = Get-RunPlan @(@{ Name = 'p'; Phase = 'prepare' }, @{ Name = 'wu'; Phase = 'update'; Anytime = $true }, @{ Name = 'a'; Phase = 'update'; Locks = 'm' }, @{ Name = 'b'; Phase = 'update'; Locks = 'm' }, @{ Name = 'c'; Phase = 'check' }) @{ p = 3; wu = 1; a = 2; b = 4; c = 1 }
        $t = Get-PlanTimes $plan 4
        "$($t.Ends.wu) $($t.Starts.b) $($t.Starts.a) $($t.Starts.c) $($t.Minutes)" | Should -Be '3 3 7 9 10'
        (Get-PlanTimes $plan 1).Minutes | Should -Be 11
        (Get-PlanTimes $plan 4 @('p', 'a', 'c')).Minutes | Should -Be 6
        $rows = @(Get-PlanView $plan 4 @('p', 'wu', 'a', 'b', 'c') @{ p = 3; wu = 1; a = 2; b = 4 })
        @($rows | ForEach-Object { "$($_.Name) $($_.Usual) $($_.Rest)" }) | Should -Be @('p 3 7', 'wu 1 7', 'b 4 3', 'a 2 1', 'c  0')
        @(Get-PlanView @(Get-RunPlan (Add-AppListSteps @(@{ Name = 'a'; Phase = 'check' }) 'x')) 4 @('a', $AppListNames[0], $AppListNames[1]) | Where-Object { $_.Internal }).Count | Should -Be 2
    }
    It 'lets steps share a lock only when both say so' {
        $steps = @{ Name = 'a'; Phase = 'check'; Locks = 'disk:shared' }, @{ Name = 'b'; Phase = 'check'; Locks = 'disk:shared' }, @{ Name = 'c'; Phase = 'check'; Locks = 'disk' }
        (Get-PlanTimes (Get-RunPlan $steps @{ a = 2; b = 2; c = 2 }) 8).Minutes | Should -Be 4
    }
    # Seconds that the steps of a real run took, one after another, and how long they take now; the times are in the output.
    It 'is much shorter than one after another' {
        $usual = @{ 'Self-update' = 1; 'PowerShell modules' = 5; 'Driver backup' = 6; 'Restore point' = 5; 'Defender definitions' = 4; 'Windows Update' = 35; 'winget apps' = 20; 'Microsoft Store apps' = 12; 'Chocolatey packages' = 3
                    'WSL' = 1; 'Node.js' = 1; 'npm global packages' = 5; 'VS Code extensions' = 2; 'pip (Python 3.15)' = 3; 'pip (Python 3.12)' = 4; '.NET tools' = 1; 'GitHub CLI extensions' = 1; 'Docker cleanup' = 2; 'Flutter' = 6
                    'Disk space report' = 20; 'Optional updates' = 1; 'Old driver versions' = 5; 'Store apps, second look' = 8; 'Disk cleanup' = 7; 'Network' = 8; 'Temperatures' = 3 }
        $real = @(Get-RealSteps)
        foreach ($s in $real) { if (-not $usual.ContainsKey($s.Name)) { $usual[$s.Name] = if ($s.Internal) { 6 } elseif ($s.Name -in 'System file check', 'Defender scan', 'Duplicate files') { 0.2 } else { 3 } } }
        $plan = @(Get-RunPlan $real $usual)   # (seconds here)
        $times = @{}
        foreach ($slots in 1, 2, 4, 8) { $times[$slots] = Get-PlanTimes $plan $slots; Write-Host ("  {0} at a time: {1:N0} s" -f $slots, $times[$slots].Minutes) }
        $t = $times[8]
        Write-Host "  With 8: $(@($plan | Sort-Object { $t.Starts[$_.Name] } | ForEach-Object { '{0} {1:N0}-{2:N0}' -f $_.Name, $t.Starts[$_.Name], $t.Ends[$_.Name] }) -join ', ')"
        $t.Minutes | Should -BeLessThan ($times[1].Minutes * 0.45)
        $times[2].Minutes | Should -BeLessThan ($times[1].Minutes * 0.7)
        # Never two with the same lock at once.
        foreach ($l in 'msi', 'wua', 'servicing', 'disk', 'winget') {
            $with = @($plan | Where-Object { $_.Locks[$l] -eq 'alone' } | Sort-Object { $t.Starts[$_.Name] }, { $t.Ends[$_.Name] })
            for ($i = 1; $i -lt $with.Count; $i++) { $t.Starts[$with[$i].Name] | Should -Not -BeLessThan $t.Ends[$with[$i - 1].Name] -Because "$l, $($with[$i].Name)" }
        }
    }
    It 'counts no time for a check that is not due today' {
        Save-StepDone 'defender-scan'
        $t = Get-MinutesToday @{ 'Defender scan' = 5.0; 'System file check' = 20.0; 'winget apps' = 1.0 } (Get-DefaultSettings)
        "$($t['Defender scan']) $($t['System file check']) $($t['winget apps'])" | Should -Be '0 20 1'
    }
}

Describe 'How many steps at a time' {
    It 'is <Slots> with the setting at <Setting>, <Threads> threads and gentle: <Gentle>' -ForEach @(
        @{ Setting = 0; Threads = 2; Gentle = $false; Slots = 2 }, @{ Setting = 0; Threads = 12; Gentle = $false; Slots = 6 }, @{ Setting = 0; Threads = 32; Gentle = $false; Slots = 8 }
        @{ Setting = 1; Threads = 32; Gentle = $false; Slots = 1 }, @{ Setting = 12; Threads = 4; Gentle = $false; Slots = 12 }, @{ Setting = 0; Threads = 32; Gentle = $true; Slots = 2 }, @{ Setting = 1; Threads = 32; Gentle = $true; Slots = 1 }
    ) { Get-RunSlots @{ StepsAtOnce = $Setting } $Gentle $Threads | Should -Be $Slots }
    It 'takes it easy on battery, and when someone is there during a scheduled run' {
        Mock Get-PCInUseReason { 'the keyboard' }
        try {
            $Run.Unattended = $false; Get-GentleReason | Should -BeNullOrEmpty
            $Run.Unattended = $true; Get-GentleReason | Should -BeLike "you're using*"
            $Run.OnBattery = $true; Get-GentleReason | Should -BeLike '*battery'
        } finally { $Run.Unattended = $true; $Run.Remove('OnBattery') }
    }
    It 'reads the setting of before, ParallelChecks <Old>, as <New>' -ForEach @(@{ Old = 4; New = 0 }, @{ Old = 8; New = 0 }, @{ Old = 0; New = 1 }, @{ Old = 1; New = 1 }, @{ Old = 2; New = 2 }, @{ Old = "'x'"; New = 0 }) {
        $file = Join-Path $TestTemp 'old.psd1'; Set-Content $file "@{ ParallelChecks = $Old }"
        (Read-Settings (Join-Path $RepoRoot 'settings.psd1') $file).StepsAtOnce | Should -Be $New
        $script:SettingProblems | Should -BeNullOrEmpty
        Set-Content $file "@{ ParallelChecks = $Old; StepsAtOnce = 5 }"
        (Read-Settings $null $file).StepsAtOnce | Should -Be 5
    }
}

Describe 'What is going on, for the menu and the tray' {
    AfterEach { $Run.View = $null; Clear-RunProgress }
    It 'names the update going on longest, and keeps the others for a run that is cut off' {
        $Run.Began = $null
        Start-RunView 'run' ''
        Set-RunViewSteps @('look', 'apps', 'npm')
        Start-PlanStep @{ Name = 'look'; Phase = 'check' } 3
        (Get-RunProgress $Run.LogRoot).Step | Should -Be 'look'
        Start-PlanStep @{ Name = 'apps'; Phase = 'update' } 3
        Start-PlanStep @{ Name = 'npm'; Phase = 'update' } 3
        $p = Get-RunProgress $Run.LogRoot
        "$($p.Step), $($p.Number) of $($p.Total), also $($p.Also)" | Should -Be 'apps, 3 of 3, also look, npm'
        Set-RunViewStep 'apps' 'OK'
        Start-PlanStep @{ Name = 'mine' } 3
        $p = Get-RunProgress $Run.LogRoot
        "$($p.Step), $($p.Number) of $($p.Total), also $($p.Also)" | Should -Be 'npm, 4 of 4, also look, mine'
        $p.Others | Should -Be 2
    }
    It 'goes on to another step when the one it named ends and nothing else starts' {
        Mock Write-Host { }
        $Run.Began = $null
        Start-RunView 'run' ''
        Set-RunViewSteps @('apps', 'windows')
        Start-PlanStep @{ Name = 'apps'; Phase = 'update' } 9
        Start-PlanStep @{ Name = 'windows'; Phase = 'update' } 9
        $x = @{ Name = 'apps'; Status = 'OK'; Note = ''; Trends = @(); Lines = New-Object 'System.Collections.Generic.List[string]'; Log = Get-LogFile 'apps'; Seconds = 1 }
        try { Save-StepResult $x (Get-Date) 1 } finally { $Run.Results.Remove('apps') }
        $p = Get-RunProgress $Run.LogRoot
        "$($p.Step), $($p.Number) of $($p.Total), $($p.Others) more" | Should -Be 'windows, 2 of 9, 0 more'
    }
}

Describe 'The length of a run' {
    It 'is what the run said, or its steps together for a run of before' {
        $h = @{ Run = '2026-12-01 03:00'; Minutes = '1.5' }, @{ Run = '2026-12-01 03:00'; Minutes = '2' }, @{ Run = '2026-12-02 03:00'; Minutes = '2' }, @{ Run = '2026-12-02 03:00'; Minutes = '3' } | ForEach-Object { [pscustomobject]$_ }
        $l = Get-RunLengths $h @([pscustomobject]@{ Run = '2026-12-02 03:00'; Measure = 'Run minutes'; Item = ''; Value = '1.4' })
        "$($l['2026-12-01 03:00']) $($l['2026-12-02 03:00'])" | Should -Be '3.5 1.4'
    }
}

Describe 'update.ps1 from start to end' {
    BeforeAll {
        # A copy with steps that do nothing, where what would touch this PC only writes down that it was called.
        $copy = Join-Path $TestTemp 'whole run'; New-Item -ItemType Directory -Force "$copy\steps" | Out-Null
        # The steps really run in PowerShells of their own (launcher\StepRunner.cs).
        New-Item -ItemType Directory "$copy\launcher" | Out-Null; Copy-Item "$RepoRoot\launcher\StepRunner.cs" "$copy\launcher"
        Copy-Item "$RepoRoot\lib", "$RepoRoot\update.ps1", "$RepoRoot\settings.psd1", "$RepoRoot\VERSION" $copy -Recurse
        Set-Content "$copy\steps\010-point.ps1" "@{ Name = 'Point'; Phase = 'prepare'; Run = { Add-Step 'Point'; if (`$env:UwTestStop) { while (-not (Test-Path `"`$LogRoot\App lists\*\*\before\installed-programs.csv`")) { Start-Sleep -Milliseconds 50 }; Start-Sleep 1; Set-Content `"`$LogRoot\state\stop-requested`" x } } }"
        Set-Content "$copy\steps\050-apps.ps1" "@{ Name = 'My apps'; Phase = 'update'; Run = { Add-Step 'My apps'; 'said by my apps' } }`r`n@{ Name = 'Left out'; Phase = 'update'; Requires = 'no-such-tool-here'; Run = { } }"
        Set-Content "$copy\steps\900-clean.ps1" "@{ Name = 'Clean'; Phase = 'last'; Run = { Add-Step 'Clean' } }"
        # For update.ps1 and the steps.
        Add-Content "$copy\lib\StepHelpers.ps1" @'

function Add-Did([string]$What) {
    foreach ($try in 1..50) { try { [IO.File]::AppendAllText("$LogRoot\..\did.txt", "$What`r`n"); return } catch { Start-Sleep -Milliseconds 20 } }
}
function Add-Step([string]$Name) {
    # (The run may be writing it right then.)
    foreach ($try in 1..50) { try { $p = [IO.File]::ReadAllText("$LogRoot\state\progress.json") | ConvertFrom-Json; break } catch { Start-Sleep -Milliseconds 20 } }
    Add-Did "step $Name of $($p.Total)"
}
function Save-AppLists([string]$Dir) { Add-Did "lists $(Split-Path $Dir -Leaf)"; New-Item -ItemType Directory -Force $Dir | Out-Null; Set-Content "$Dir\installed-programs.csv" "`"DisplayName`",`"DisplayVersion`",`"Publisher`"`r`n`"App`",`"$(if ($Dir -like '*after') { 2 } else { 1 })`",`"P`"" }
'@
        Add-Content "$copy\lib\Tray.ps1" @'

function Test-IsAdmin { $true }
function Enter-SingleRun { $true }
foreach ($f in 'Exit-SingleRun', 'Start-KeepAwake', 'Stop-KeepAwake', 'Disable-QuickEdit', 'Disable-ConsoleInput', 'Restore-ConsoleInput', 'Register-LinkHandler', 'Show-Toast', 'Write-RunEvent', 'Send-PushNotification', 'Send-HealthDropAlert', 'Start-Process') { Set-Item "function:$f" { } }
function Wait-ForUser { }
function Get-PreflightState { @{} }
function Test-Preflight { @{ Problems = @(); Warnings = @(); OnBattery = $false } }
function Get-PCInUseReason { }
function Test-RestartPending { $true }
function Get-RestartPendingReasons { 'a test' }
function Start-CleanupSizes { Add-Did 'sizes'; $ps = [powershell]::Create().AddScript('1'); @{ PowerShell = $ps; Handle = $ps.BeginInvoke() } }
function Receive-CleanupSizes { , @() }
function Send-RunAlerts { Add-Did "alerts done=$($Run.View.Done)"; if ($env:UwTestBreak) { throw 'no network' } }
function Send-WeeklyDigest { }
function Request-MorningSummary($Summary) { Add-Did "morning $($Summary.Title -replace '\(.*?\)', '')" }
function Write-MonthPage { Add-Did "month done=$($Run.View.Done) outcome=$($Run.View.Outcome)"; if ($env:UwTestBreak) { throw 'disk full' } }
function Write-HistoryPage { Add-Did "history done=$($Run.View.Done)"; if ($env:UwTestBreak) { throw 'disk full' } }
function Install-WaitingUpdate { Add-Did 'self-update' }
function Invoke-RestartIfNeeded { Add-Did 'restart' }
if ($env:UwTestCrash) { function Set-PlanOrder { throw 'a crash' } }
function Write-RunSummary { Add-Did "summary done=$($Run.View.Done)" }
'@
        function Invoke-WholeRun([string]$Settings = '', [string[]]$Options = @()) {
            Remove-Item "$copy\did.txt", "$copy\update-logs" -Recurse -Force -ErrorAction SilentlyContinue
            Set-Content "$copy\settings.local.psd1" "@{ Notifications = `$false; WriteEventLog = `$false; SuggestNewSteps = `$false; WaitWhileInUse = `$false; $Settings }"
            $said = powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$copy\update.ps1" -Unattended @Options 2>&1 | Out-String
            @{ Code = $LASTEXITCODE; Said = $said; Did = @(Get-Content "$copy\did.txt" -ErrorAction SilentlyContinue); View = Get-RunView "$copy\update-logs"
               History = $(if (Test-Path "$copy\update-logs\history.csv") { @(Import-Csv "$copy\update-logs\history.csv") } else { $said }); Trends = $(if (Test-Path "$copy\update-logs\trends.csv") { @(Import-Csv "$copy\update-logs\trends.csv") })
               Report = "$(Get-ChildItem "$copy\update-logs\Report" -Recurse -Filter *.html -ErrorAction SilentlyContinue | Get-Content -Raw)" }
        }
    }
    AfterEach { $env:UwTestBreak = $null; $env:UwTestStop = $null; $env:UwTestCrash = $null }
    It 'lists the apps around the steps, says it is done after the summary, and writes the pages of all runs after that' {
        $r = Invoke-WholeRun
        # (Those of one part run side by side.)
        @($r.Did[0..1] | Sort-Object) + $r.Did[2] + @($r.Did[3..4] | Sort-Object) | Should -Be @('lists before', 'step Point of 5', 'step My apps of 5', 'lists after', 'step Clean of 5') -Because $r.Said
        $r.Did | Select-Object -Skip 5 | Should -Be @('sizes', 'summary done=False', 'alerts done=True', 'morning Updates : 1 app updated', 'month done=True outcome=', 'history done=True', 'self-update', 'restart') -Because $r.Said
        $r.Said | Should -BeLike '*Running the steps, up to * at a time...*'
        $r.Said | Should -Not -BeLike '*one after another*'
        $r.Code | Should -Be 0
        @($r.History | ForEach-Object Step) | Should -Be @('Point', 'My apps', 'Clean')   # not the lists
        @($r.Trends | Where-Object Measure -eq 'Run minutes').Count | Should -Be 1
        $r.Report | Should -BeLike '*3 steps, * min on*'
        $r.Report | Should -BeLike '*said by my apps*'
        $r.Report | Should -Not -BeLike '*What is installed*'
        @($r.View.Steps | ForEach-Object Name) | Should -Contain 'What is installed, before'
        "$($r.View.Done) $($r.View.Outcome)" | Should -Be 'True '
        Test-Path "$copy\update-logs\state\progress.json" | Should -BeFalse
    }
    It 'loses nothing when the alerts and the pages at the end fail' {
        $env:UwTestBreak = '1'
        $r = Invoke-WholeRun
        $r.Code | Should -Be 0
        $r.View.Outcome | Should -BeNullOrEmpty
        $r.View.Report | Should -BeLike '*.html'
        $r.History.Count | Should -Be 3
        $r.Did[-4..-1] | Should -Be @('month done=True outcome=', 'history done=True', 'self-update', 'restart')
        $r.Said | Should -BeLike "*Couldn't send the alerts: no network*Couldn't write the page about all runs: disk full*"
    }
    It 'keeps its own steps out of the history when an error ends it too' {
        $env:UwTestCrash = '1'
        $r = Invoke-WholeRun
        $r.View.Outcome | Should -Be 'broken'
        @($r.History | ForEach-Object Step | Sort-Object) | Should -Be @('Clean', 'My apps', 'Point') -Because $r.Said
    }
    It 'still says what changed when it is stopped, and does not restart' {
        $env:UwTestStop = '1'
        $r = Invoke-WholeRun
        $r.Did | Should -Contain 'lists after'
        $r.Did | Should -Contain 'month done=True outcome=stopped'
        $r.Did | Should -Not -Contain 'restart'
        @($r.History | ForEach-Object Step) | Should -Be @('Point')
        $r.Report | Should -BeLike '*App*'
    }
    It 'makes the lists itself when only some steps run, and none when they are off' {
        $r = Invoke-WholeRun -Options '-Only', 'My apps'
        @($r.Did | Where-Object { $_ -like 'lists*' }) | Should -Be @('lists before', 'lists after')
        @($r.History | ForEach-Object Step) | Should -Be @('My apps')
        $r = Invoke-WholeRun 'SaveAppLists = $false; StepsAtOnce = 1'
        @($r.Did | Where-Object { $_ -like 'lists*' }) | Should -BeNullOrEmpty
        @($r.Did | Where-Object { $_ -like 'step*' }) | Should -Be @('step Point of 3', 'step My apps of 3', 'step Clean of 3')
    }
}
