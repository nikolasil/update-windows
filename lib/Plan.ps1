# The plan of a run: which steps may run beside each other, and which wait for which. Invoke-RunPlan (lib\Runner.ps1) runs it.
# Uses $Run (created in update.ps1) for Settings, LogRoot, View and Results.
#
# What a step says about it (all optional):
#   Phase     'prepare' (before anything changes: starts at once), 'update' (after all of 'prepare'), 'check' (after all of
#             'update') or 'last' (after all others)
#   Anytime   $true: doesn't wait for its phase, only for the steps in After. For a check that updates don't change, or
#             a step that only looks at first and calls Wait-StepGate before it changes something.
#   After     names of steps it waits for too (wildcards work); one that doesn't run doesn't count
#   Locks     what it needs for itself: two steps with the same lock never run at the same time, unless both say
#             ':shared' after it. In use: 'msi' (installers), 'winget', 'wua' (Windows Update), 'servicing' (parts of
#             Windows, drivers), 'pip', 'dotnet', 'disk' (reads or writes a lot), 'network'.
# A step without a Phase, as your own ones usually are, runs alone: after all steps before it, and before all after it.

$PlanPhases = 'prepare', 'update', 'check', 'last'

# The plan for $Steps, in their order; $Usual: the minutes each one usually takes, by name. One entry for each step:
#   Step, Name
#   WaitsFor  names of the steps that have to be done before it starts
#   Gate      for a step that begins early: the names Wait-StepGate waits for
#   Locks     name -> 'alone' or 'shared'
#   Alone     nothing else runs meanwhile
#   Usual     minutes (0: not known)
function Get-RunPlan([object[]]$Steps, [hashtable]$Usual = @{}) {
    $part = 0
    $plan = @(foreach ($s in @($Steps | Where-Object { $_ })) {
        # Parallel is the old word for a check that only looks; steps of your own may still have it.
        $phase = if ($s.Phase) { "$($s.Phase)" } elseif ($s.Parallel) { 'check' } else { '' }
        if ($phase -and $PlanPhases -notcontains $phase) {
            Add-StepProblem "$($s.Name): its Phase '$phase' isn't one of $($PlanPhases -join ', '), so it ran alone."
            $phase = ''
        }
        $locks = @{}
        foreach ($l in @($s.Locks | Where-Object { $_ })) {
            $name, $how = "$l".ToLowerInvariant() -split ':', 2
            if ($how -ne 'shared') { $locks[$name] = 'alone' } elseif (-not $locks[$name]) { $locks[$name] = 'shared' }
        }
        # One that runs alone cuts the run in two: Part tells which steps are on the same side.
        if (-not $phase) { $part++ }
        $minutes = if ($null -ne $Usual[$s.Name]) { $Usual[$s.Name] } elseif ($s.Usual) { $s.Usual } else { 0 }
        @{ Step = $s; Name = "$($s.Name)"; WaitsFor = @(); Gate = [string[]]@(); Locks = $locks; Alone = -not $phase; Usual = [double]$minutes; Phase = $phase; Part = $part }
        if (-not $phase) { $part++ }
    })

    $alone = $null; $since = @()   # the last one that runs alone, and the steps after it
    foreach ($p in $plan) {
        if ($p.Alone) {
            $p.WaitsFor = [string[]]@(@($alone) + $since | Where-Object { $_ })
            $alone = $p.Name; $since = @()
            continue
        }
        $since += $p.Name
        # Only steps on the same side of one that runs alone: those before it are done, those after it can't be waited for.
        $others = @($plan | Where-Object { $_.Part -eq $p.Part -and $_ -ne $p })
        $names = { param($phases) foreach ($o in $others) { if ($phases -contains $o.Phase) { $o.Name } } }
        $wait = @($alone | Where-Object { $_ })
        if ($p.Step.Anytime) { if ($p.Phase -eq 'update') { $p.Gate = [string[]]@(& $names 'prepare') } }
        elseif ($p.Phase -eq 'update') { $wait += @(& $names 'prepare') }
        elseif ($p.Phase -eq 'check') { $wait += @(& $names @('prepare', 'update')) }
        elseif ($p.Phase -eq 'last') { $wait += @(& $names @('prepare', 'update', 'check')) }
        foreach ($a in @($p.Step.After | Where-Object { $_ })) { $wait += @(foreach ($o in $others) { if ($o.Name -eq $a -or $o.Name -like $a) { $o.Name } }) }
        $p.WaitsFor = [string[]]@($wait | Select-Object -Unique)
    }

    $circle = @(Get-PlanCircle $plan)
    if (-not $circle.Count) { return $plan }
    # Nobody would ever start: the old way, then.
    Add-StepProblem "These steps wait for each other: $($circle -join ', '). This run did all steps one after another."
    $before = @()
    foreach ($p in $plan) { $p.Alone = $true; $p.Gate = [string[]]@(); $p.WaitsFor = [string[]]$before; $before = @($p.Name) }
    $plan
}

# The steps that would never start, because they wait for each other (or for such a step).
function Get-PlanCircle($Plan) {
    $left = @{}
    foreach ($p in $Plan) { $left[$p.Name] = @($p.WaitsFor) + @($p.Gate) }
    do {
        $free = @($left.Keys | Where-Object { -not @($left[$_] | Where-Object { $left.ContainsKey($_) }).Count })
        foreach ($n in $free) { $left.Remove($n) }
    } while ($free.Count)
    @($Plan | ForEach-Object { $_.Name } | Where-Object { $left.ContainsKey($_) })
}

# How many steps run at the same time (StepsAtOnce; 0: half of what the processor can do at once, 2 to 8). $Gentle: at most 2.
function Get-RunSlots([hashtable]$Settings, [bool]$Gentle, [int]$Processors = [Environment]::ProcessorCount) {
    $slots = [int]$Settings.StepsAtOnce
    if ($slots -le 0) { $slots = [math]::Max(2, [math]::Min(8, [math]::Floor($Processors / 2))) }
    if ($Gentle) { $slots = [math]::Min(2, $slots) }
    $slots
}

# Why a run should take it easy: on battery, or a scheduled one while someone uses the PC. $null: it needn't.
function Get-GentleReason {
    if ($Run.OnBattery) { return 'the PC is on battery' }
    if ($Run.Unattended -and (Get-PCInUseReason)) { return "you're using the PC" }
    $null
}

# The usual minutes without those of the steps that only run once in a while, and not today.
function Get-MinutesToday([hashtable]$Usual, [hashtable]$Settings) {
    $today = $Usual.Clone()
    foreach ($x in @('System file check', 'system-file-check', 'SystemFileCheckEveryDays'), @('Defender scan', 'defender-scan', 'DefenderScanEveryDays'), @('Duplicate files', 'duplicate-files', 'DuplicateFilesEveryDays')) {
        $last = Get-StepLastDone $x[1]
        if ($last -and $last.AddDays($Settings[$x[2]]) -gt (Get-Date)) { $today[$x[0]] = 0.0 }
    }
    $today
}

# Works out when each step would run with $Slots at a time, the way Invoke-RunPlan starts them (the longest way to the end
# first): @{ Minutes (all of it); Starts; Ends (name -> minutes) }. $Runs: the names of those that run; the others take no time.
function Get-PlanTimes($Plan, [int]$Slots, [string[]]$Runs = @($Plan | ForEach-Object { $_.Name })) {
    $plan = @($Plan)
    $by = @{}; $needs = @{}; $then = @{}; $long = @{}; $order = @{}; $after = @{}
    $does = New-Object 'System.Collections.Generic.HashSet[string]' (, [string[]]$Runs)
    for ($i = 0; $i -lt $plan.Count; $i++) {
        $n = $plan[$i].Name; $by[$n] = $plan[$i]; $order[$n] = $i; $then[$n] = @()
        $long[$n] = if ($does.Contains($n)) { $plan[$i].Usual } else { 0.0 }
        # One at a time: just their order.
        $after[$n] = if ($Slots -gt 1) { @($plan[$i].WaitsFor) } elseif ($i) { @($plan[$i - 1].Name) } else { @() }
        $needs[$n] = $after[$n].Count
    }
    foreach ($n in @($by.Keys)) { foreach ($w in $after[$n]) { $then[$w] += $n } }
    # The longest way from the start of each step to the end of the run.
    $way = @{}
    $measure = { param($n) if (-not $way.ContainsKey($n)) { $most = 0.0; foreach ($t in $then[$n]) { $w = & $measure $t; if ($w -gt $most) { $most = $w } }; $way[$n] = $long[$n] + $most }; $way[$n] }
    foreach ($n in $by.Keys) { [void](& $measure $n) }

    $now = 0.0; $starts = @{}; $ends = @{}; $running = @{}; $held = @{}
    $ready = New-Object 'System.Collections.Generic.List[string]'
    foreach ($p in $plan) { if (-not $needs[$p.Name]) { $ready.Add($p.Name) } }
    while ($ends.Count -lt $plan.Count) {
        foreach ($n in @($ready | Sort-Object { -$way[$_] }, { $order[$_] })) {
            if ($running.Count -ge $Slots) { break }
            $locks = $by[$n].Locks
            if (@($locks.Keys | Where-Object { $held[$_] -and ($locks[$_] -eq 'alone' -or $held[$_].How -eq 'alone') }).Count) { continue }
            foreach ($l in $locks.Keys) { if ($held[$l]) { $held[$l].Count++ } else { $held[$l] = @{ How = $locks[$l]; Count = 1 } } }
            [void]$ready.Remove($n)
            $starts[$n] = $now; $running[$n] = $now + $long[$n]
        }
        # The next one that ends; one at its gate ends once that is open.
        $next = $null
        foreach ($n in $running.Keys) {
            if (@($by[$n].Gate | Where-Object { -not $ends.ContainsKey($_) }).Count) { continue }
            if (-not $next -or $running[$n] -lt $running[$next] -or ($running[$n] -eq $running[$next] -and $order[$n] -lt $order[$next])) { $next = $n }
        }
        if (-not $next) { break }   # (all wait for each other: Get-RunPlan gives no such plan)
        $now = [math]::Max($now, $running[$next])
        $ends[$next] = $now; $running.Remove($next)
        foreach ($l in $by[$next].Locks.Keys) { $held[$l].Count--; if (-not $held[$l].Count) { $held.Remove($l) } }
        foreach ($t in $then[$next]) { $needs[$t]--; if (-not $needs[$t]) { $ready.Add($t) } }
    }
    @{ Minutes = $now; Starts = $starts; Ends = $ends }
}

# The steps for the run's window ($Run.View.Steps), in the order they are likely to start. $Usual: the minutes that are known.
# Each has Usual, and Rest: how long the run still takes after it (its window works out the time left with them).
function Get-PlanView($Plan, [int]$Slots, [string[]]$Runs, [hashtable]$Usual = @{}) {
    $times = Get-PlanTimes $Plan $Slots $Runs
    $i = 0
    $rows = @(foreach ($p in @($Plan)) { if ($Runs -contains $p.Name) { [pscustomobject]@{ Name = $p.Name; Start = [double]$times.Starts[$p.Name]; At = $i++; Internal = [bool]$p.Step.Internal } } })
    foreach ($r in @($rows | Sort-Object Start, At)) {
        $s = [ordered]@{ Name = $r.Name; State = 'waiting'; Note = '' }
        if ($null -ne $Usual[$r.Name]) { $s.Usual = [math]::Round($Usual[$r.Name], 2) }
        $s.Rest = [math]::Round($times.Minutes - $times.Ends[$r.Name], 2)
        if ($r.Internal) { $s.Internal = $true }
        $s
    }
}

# As a step starts: for the run's window, and for the menu and the tray (Set-RunProgress), which name one step: the update that
# has been going on longest, or else the check. Also: the others going on, for when the run is cut off (Others: how many).
function Start-PlanStep([hashtable]$Step, [int]$Total) {
    if (-not $Run.Began) { $Run.Began = [ordered]@{} }
    $Run.Began[$Step.Name] = @{ At = Get-Date; Update = "$($Step.Phase)" -in 'prepare', 'update', '' }
    $Run.Total = $Total
    Set-RunViewStep $Step.Name 'running'
    Save-PlanProgress
}

# The same as a step ends (Save-StepResult): one that is done isn't what the run is on.
function Save-PlanProgress {
    if (-not $Run.Began -or -not $Run.Began.Count) { return }
    $on = @(if ($Run.View) { @($Run.View.Steps | Where-Object { $_.State -eq 'running' } | ForEach-Object { $_.Name }) } else { @($Run.Began.Keys)[-1] })
    $on = @($Run.Began.Keys | Where-Object { $on -contains $_ })
    if (-not $on.Count) { return }
    $main = @(@($on | Where-Object { $Run.Began[$_].Update }) + $on)[0]
    Save-StateFile (Get-ProgressPath) (ConvertTo-Json ([ordered]@{
        Run = $Run.Started.ToString('s'); Step = $main; Number = $Run.Began.Count; Total = [math]::Max($Run.Began.Count, [int]$Run.Total)
        StepStarted = $Run.Began[$main].At.ToString('s'); Also = "$(@($on | Where-Object { $_ -ne $main }) -join ', ')"; Others = $on.Count - 1 }))
}

# ----- The lists of installed apps, before and after -----

# Two steps that save them into $Dir\before and $Dir\after (Save-AppLists): the first before anything changes, the second
# beside the cleanup, once everything else is done. They never fail: a second try would come too late.
$AppListNames = 'What is installed, before', 'What is installed, after'
function New-AppListSteps([string]$Dir) {
    @{
        Name = $AppListNames[0]; Phase = 'prepare'; Internal = $true; Usual = 0.1; Variables = @{ Dir = $Dir }
        Run  = {
            try { "Saved: $(@(Save-AppLists (Join-Path $Dir 'before')) -join ', ')." } catch { "Couldn't save the app lists: $_" }
            $global:LASTEXITCODE = 0
        }
    }
    @{
        Name = $AppListNames[1]; Phase = 'last'; Internal = $true; Usual = 0.1; Variables = @{ Dir = $Dir }
        Run  = {
            if (-not (Test-Path -LiteralPath (Join-Path $Dir 'before\installed-programs.csv'))) { 'There is no list from before the run to compare with.'; return }
            try { "Saved: $(@(Save-AppLists (Join-Path $Dir 'after')) -join ', ')." } catch { "Couldn't save the app lists: $_" }
            $global:LASTEXITCODE = 0
        }
    }
}

# $Steps with those two: the first one at the start (after a Self-update that runs alone: that changes no app), the other at the end.
function Add-AppListSteps($Steps, [string]$Dir) {
    $all = @($Steps); $lists = @(New-AppListSteps $Dir)
    $first = @(if ($all.Count -and $all[0].Name -eq 'Self-update' -and -not $all[0].Phase) { $all[0] })
    $first + $lists[0] + @($all | Select-Object -Skip $first.Count) + $lists[1]
}

# Whether the lists in $Dir are whole: this one is written last.
function Test-AppLists([string]$Dir) { Test-Path -LiteralPath (Join-Path $Dir 'installed-programs.csv') }

# They are the run's own work: not among the results, in the history or in the report.
function Remove-InternalResults($Steps) {
    foreach ($s in @($Steps | Where-Object { $_.Internal })) {
        foreach ($of in 'Results', 'Notes', 'Minutes', 'Output', 'Skipped', 'Stuck') { if ($Run[$of] -and $Run[$of].Contains($s.Name)) { $Run[$of].Remove($s.Name) } }
    }
}
