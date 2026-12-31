# Loading step definitions from steps\ and running them.
# Uses $Run (created in update.ps1) for Settings, Only, Skip, Results and Notes.
#
# A step file returns one or more hashtables:
#   Name      (required) shown in the summary and matched by -Only / -Skip / DisabledSteps
#   Run       (required) scriptblock with the work. It runs in its own runspace, so it only sees
#             $Settings, $Results, $LogRoot, the functions in lib\StepHelpers.ps1 and its own Variables.
#   Help      what it does, in a few words, for the menu (Get-StepHelp has those of the steps in steps\)
#   Requires  commands that must exist, e.g. 'choco'; otherwise the step is left out
#   Detect    scriptblock; the step is left out when it finds nothing on this PC (the extra steps)
#   When      scriptblock; the step is left out when it returns false (e.g. a setting is off)
#   WhenNot   why it is left out then, in a few words (default: turned off in settings)
#   Timeout   minutes before the step is stopped (StepTimeouts in settings.psd1 overrides it)
#   Heavy     $true for a long, battery-hungry step: left out on battery (LightRunOnBattery)
#   Parallel  $true for a check that only looks (changes nothing, needs no other step): checks
#             next to each other run side by side, ParallelChecks at a time (Invoke-StepGroup)
#   Variables hashtable of extra variables to pass into Run (and Check)
#   Check     optional scriptblock for update.cmd -Check: finds what Run would update without
#             changing anything, and says so with Set-StepNote (e.g. '3 available')
# A step fails if Run throws or the last program it ran returned a non-zero exit code.

$StepHelpersPath = Join-Path $PSScriptRoot 'StepHelpers.ps1'

# Something wrong with a step's file: said now, in the run's report and under the menu's steps ($Run.StepProblems).
function Add-StepProblem([string]$Text) {
    Write-Host $Text -ForegroundColor Red
    if ($Run) { $Run.StepProblems = @($Run.StepProblems | Where-Object { $_ }) + $Text }
}

# Reads a folder's *.ps1 (steps\, my-steps\) in file-name order and returns the step definitions they contain.
# $AdminOnly: passes over files that others than administrators can change.
function Get-StepDefinitions([string]$Directory, [switch]$AdminOnly) {
    foreach ($file in (Get-ChildItem -LiteralPath $Directory -Filter '*.ps1' | Sort-Object Name)) {
        if ($AdminOnly -and -not (Test-AdminOnly $file.FullName)) {
            Add-StepProblem "$(Split-Path $Directory -Leaf)\$($file.Name) was left out: any program on this PC can change it, and steps run as administrator. A file that was moved here stays like that: delete it here, and copy it in instead."
            continue
        }
        try { $defs = @(& (Get-ScriptFile $file.FullName)) }
        catch { Add-StepProblem "$(Split-Path $Directory -Leaf)\$($file.Name) couldn't be loaded: $("$_" -replace '\s*[\r\n]+\s*', ' ')"; continue }
        foreach ($d in $defs) {
            if ($d -isnot [hashtable] -or -not $d.Name -or $d.Run -isnot [scriptblock]) {
                Add-StepProblem "$(Split-Path $Directory -Leaf)\$($file.Name): a step needs at least Name and Run - ignored."
                continue
            }
            if ($d.Check -and $d.Check -isnot [scriptblock]) { $d.Remove('Check') }
            $d.File = $file.Name
            $d
        }
    }
}

# The steps' names in the order they run: what the menu and the settings window offer to pick from.
function Get-StepNames([string]$Root) { [string[]]@(Get-AllSteps $Root | ForEach-Object { $_.Name }) }

# True when the name matches -Only (if given) and matches neither -Skip nor DisabledSteps.
function Test-StepSelected([string]$Name) {
    $matchesAny = { param($patterns) foreach ($p in $patterns) { if ($p -and ($Name -eq $p -or $Name -like "*$p*")) { return $true } }; $false }
    if ($Run.Only.Count -and -not (& $matchesAny $Run.Only)) { return $false }
    -not (& $matchesAny (@($Run.Skip) + @($Run.Settings.DisabledSteps)))
}

# Why a step won't run, or $null when it will.
function Get-StepSkipReason([hashtable]$Step) {
    if (-not (Test-StepSelected $Step.Name)) { return 'not selected (-Only / -Skip / DisabledSteps)' }
    foreach ($tool in @($Step.Requires)) {
        if ($tool -and -not (Test-Tool $tool)) { return "$tool is not installed" }
    }
    if ($Step.Detect -and -not (Test-ToolFound $Step)) { return 'not found on this PC' }
    # (One of your own may have a mistake in it.)
    $when = try { -not $Step.When -or (& $Step.When) } catch { return "its When can't be worked out: $($_.Exception.Message)" }
    if (-not $when) { return $(if ($Step.WhenNot) { $Step.WhenNot } else { 'turned off in settings' }) }
    if ($Step.Heavy -and $Run.OnBattery -and $Run.Settings.LightRunOnBattery) { return 'on battery - waits for a run on the charger (LightRunOnBattery)' }
    $null
}

function Get-StepTimeout([hashtable]$Step) {
    $t = $Run.Settings.StepTimeouts[$Step.Name]
    if (-not $t) { $t = $Step.Timeout }
    if (-not $t) { $t = $Run.Settings.StepTimeoutMinutes }
    $t
}

# Prints every step and whether it would run (update.ps1 -List).
function Show-StepList($Steps) {
    foreach ($s in $Steps) {
        $reason = Get-StepSkipReason $s
        if ($reason) { Write-Host ("  {0,-24} skipped: {1}" -f $s.Name, $reason) -ForegroundColor DarkGray }
        else { Write-Host ("  {0,-24} runs  ({1}, limit {2} min{3})" -f $s.Name, $s.File, (Get-StepTimeout $s), $(if ($s.Check) { ', can check' })) -ForegroundColor Green }
    }
}

# The step as update.cmd -Check runs it: its Check block in place of Run. $null if it has none.
function ConvertTo-CheckStep([hashtable]$Step) {
    if (-not $Step.Check) { return $null }
    $check = @{}
    foreach ($k in $Step.Keys) { $check[$k] = $Step[$k] }
    $check.Run = $Step.Check
    $check
}

# Kills every process this script started (and their children), except console hosts. $Of: those of another process.
function Stop-ChildProcesses([int]$Of = $PID) {
    # Windows gives ids out again: a process older than its "parent" was started by one long gone, and isn't ours.
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name, CreationDate)
    $tree = @{ $Of = ($all | Where-Object { $_.ProcessId -eq $Of }).CreationDate }; $kill = @()
    if ($Of -ne $PID -and -not $tree[$Of]) { return }   # it has ended
    do {
        $new = @($all | Where-Object { $tree.ContainsKey([int]$_.ParentProcessId) -and -not $tree.ContainsKey([int]$_.ProcessId) -and
                                       $_.CreationDate -and $_.CreationDate -ge $tree[[int]$_.ParentProcessId] })
        foreach ($p in $new) { $tree[[int]$p.ProcessId] = $p.CreationDate }
        $kill += $new | Where-Object { $_.Name -notin 'conhost.exe', 'OpenConsole.exe' }
    } while ($new.Count)
    foreach ($p in $kill) {
        Write-Host "Stopping $($p.Name) (PID $($p.ProcessId))"
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
}

# Creates a runspace with the step helpers loaded and starts the step in it.
function Start-StepRunspace([hashtable]$Step, $Output) {
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $iss.ExecutionPolicy = 'Bypass'
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'
    $rs.Open()
    $vars = @{ Settings = $Run.Settings; Results = $Run.Results; LogRoot = $Run.LogRoot }
    if ($Step.Variables) { foreach ($k in $Step.Variables.Keys) { $vars[$k] = $Step.Variables[$k] } }
    foreach ($k in $vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $vars[$k]) }

    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    # All output streams become text lines. Warnings lose their "WARNING:" label when turned
    # into text, so add it back (it's how warnings are detected). What a program writes to stderr
    # (code, npm, ... print notices there) arrives as an error record that would be shown with
    # "NativeCommandError", the line of the step and so on: keep just its text. Any other error
    # record is an error in the step's own script: mark it (##error) so the step turns yellow.
    [void]$ps.AddScript(@'
param($Code, $HelpersPath)
. $HelpersPath
$global:LASTEXITCODE = 0
& ([scriptblock]::Create($Code)) *>&1 |
    ForEach-Object {
        if ($_ -is [System.Management.Automation.WarningRecord]) { "WARNING: $($_.Message)" }
        elseif ($_ -is [System.Management.Automation.ErrorRecord] -and $_.Exception -is [System.Management.Automation.RemoteException]) { "$($_.Exception.Message)" }
        elseif ($_ -is [System.Management.Automation.ErrorRecord]) { '##error'; $_ }
        else { $_ }
    } |
    Out-String -Stream
'@).AddArgument($Step.Run.ToString()).AddArgument($StepHelpersPath)

    $in = New-Object 'System.Management.Automation.PSDataCollection[psobject]'; $in.Complete()
    @{ PowerShell = $ps; Runspace = $rs; Handle = $ps.BeginInvoke($in, $Output) }
}

# Warning lines that don't mean anything went wrong: Node.js deprecation notices that
# tools built on Node (code, npm, ...) print to stderr, and Chocolatey's count of its own checks when a restart is
# waiting (Windows status says that).
function Test-IgnoredWarning([string]$Line) {
    $Line -match '(?i)DeprecationWarning|--trace-deprecation|^\d+ validations performed\.'
}

# ----- Warnings that come back -----
# A check that warns about the same thing run after run says so ("still there since 2026-12-03")
# instead of warning as if it were new. What was warned about is kept in state\warnings-seen.json:
# per warning, the step, its text with the numbers left out (so "BIOS 4 years old" and "5 years old"
# are the same) and the day it was first seen. A warning that isn't there any more is forgotten, but
# only for steps that ran this time.

function Get-WarningKey([string]$Step, [string]$Line) {
    "$Step|$((($Line -replace '^WARNING:\s*', '') -replace '\d+', '#').Trim())"
}

# Loads what earlier runs warned about; without this (a check run) nothing is annotated or kept.
function Import-WarningMemory {
    $Run.WarningsBefore = @{}; $Run.WarningsNow = @{}; $Run.WarningsOld = @()
    $file = Join-Path $Run.LogRoot 'state\warnings-seen.json'
    try {
        if (Test-Path -LiteralPath $file) {
            foreach ($e in @(Get-Content -LiteralPath $file -Raw | ConvertFrom-Json)) {
                if ($e -and $e.Key) { $Run.WarningsBefore[$e.Key] = "$($e.Since)"; $Run.WarningsOld += $e }
            }
        }
    } catch { }   # unreadable: start over
}

# A step's output lines, with " (still there since DATE)" added to each warning an earlier run gave
# too; notes what this run warned about for Save-WarningMemory.
function Add-WarningAges([string]$Step, [string[]]$Lines) {
    if ($null -eq $Run.WarningsBefore) { return $Lines }
    $today = $Run.Started.ToString('yyyy-MM-dd')
    foreach ($l in @($Lines)) {
        if ($l -notlike 'WARNING:*' -or (Test-IgnoredWarning $l)) { $l; continue }
        $key = Get-WarningKey $Step $l
        $since = $Run.WarningsBefore[$key]
        $Run.WarningsNow[$key] = @{ Step = $Step; Since = $(if ($since) { $since } else { $today }) }
        if ($since -and $since -ne $today) { "$l (still there since $since)" } else { $l }
    }
}

# Keeps this run's warnings (and those of steps that didn't run) for the next run.
function Save-WarningMemory {
    if ($null -eq $Run.WarningsNow) { return }
    $ran = @($Run.Results.Keys)
    $keep = @($Run.WarningsOld | Where-Object { $ran -notcontains $_.Step })
    $now = @($Run.WarningsNow.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Key = $_.Key; Step = $_.Value.Step; Since = $_.Value.Since } })
    $dir = Join-Path $Run.LogRoot 'state'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Write-FileSafely (Join-Path $dir 'warnings-seen.json') @(ConvertTo-Json -InputObject @($keep + $now) -Depth 3)
}

# Output that suggests a step failed because of the network (no connection, a timeout, a server
# that didn't answer) rather than because of the step itself - worth one more try.
function Test-NetworkFailure([string[]]$Lines) {
    $pattern = '(?i)timed? ?out|could ?n.t (resolve|connect)|connection (was )?(reset|refused|closed|aborted)|' +
               'name (or service )?not (known|resolved)|no such host|network (is )?unreachable|temporary failure|' +
               'unable to connect|remote name could not be resolved|internet connection|' +
               'ECONNRESET|ETIMEDOUT|ECONNREFUSED|ENOTFOUND|EAI_AGAIN|getaddrinfo|' +
               'Max retries exceeded|NewConnectionError|ReadTimeoutError|SSL(Error| connection)|' +
               '\b(502|503|504)\b|0x80072(EE2|EE7|EFD|EFE|F8F|F78)|0x8024402[0-9A-F]|0x80244022|0x8A15000F|InternetOpenUrl'
    @(@($Lines) -match $pattern).Count -gt 0
}

# Steps that failed the same way (the same status) in each of their last $Runs runs in $History
# (history.csv rows): step name -> @{ Status; Count (how many runs in a row) }. Being stopped by you
# doesn't count. Such a step gets no second try (it would only fail again), and the summary says so.
function Get-RepeatedFailures($History, [int]$Runs = 3) {
    $found = @{}
    foreach ($g in @($History | Group-Object Step)) {
        $rows = @($g.Group | Sort-Object Run -Descending)
        $first = "$($rows[0].Status)"
        if ($first -notlike 'FAILED*' -or $first -like '*stopped by you*') { continue }
        $count = 0
        foreach ($r in $rows) { if ("$($r.Status)" -eq $first) { $count++ } else { break } }
        if ($count -ge $Runs) { $found[$g.Name] = @{ Status = $first; Count = $count } }
    }
    $found
}

# The line of a failed step's output that most likely says why: the last error line, or the status.
function Get-FailureCause([string[]]$Lines, [string]$Status) {
    $errors = @(@($Lines) | Where-Object { $_ -match '(?i)(^|[\s:])(error|failed|failure|denied|not found|cannot|can.t|unable)\b' -and $_ -notmatch '^\s*At line|^\s*\+|CategoryInfo|FullyQualifiedErrorId' })
    $line = if ($errors.Count) { $errors[-1] } else { $Status -replace '^FAILED \((.*)\)$', '$1' }
    $line = "$line".Trim()
    if ($line.Length -gt 200) { $line = $line.Substring(0, 197) + '...' }
    $line
}

# For the summary and the report: "<step> failed the same way 4 runs in a row (...). The cause is
# most likely: <line>." for each step in $Stuck (from Invoke-Step).
function Get-StuckWarnings($Stuck) {
    if (-not $Stuck) { return }
    foreach ($name in @($Stuck.Keys)) {
        $s = $Stuck[$name]
        "$name has failed the same way $($s.Count) runs in a row ($($s.Status)), so it wasn't tried twice. The cause is most likely: $($s.Cause). Its log has the details; it won't fix itself."
    }
}

# The order steps run in when checks run side by side: every Parallel step moves up to where the
# first one is, so they all run in one group; the rest keep their order (the slower checks that
# can't run beside others - Defender scan, system file check, ... - then come after the group).
function Get-RunOrder($Steps) {
    $all = @($Steps)
    $first = -1
    for ($i = 0; $i -lt $all.Count; $i++) { if ($all[$i].Parallel) { $first = $i; break } }
    if ($first -lt 0) { return $all }
    @($all[0..($first - 1)] | Where-Object { $first -gt 0 }) + @($all | Where-Object { $_.Parallel }) +
        @($all[$first..($all.Count - 1)] | Where-Object { -not $_.Parallel })
}

# ----- Running a step -----
# A step's run is kept in a hashtable (New-StepExec): its output so far, whether it warned, its
# note and trends. Read-StepOutput takes in new output, Complete-StepExec ends the run and works
# out its status, Save-StepResult records it. Invoke-Step runs one step and shows its output as
# it comes; Invoke-StepGroup runs several checks at once and shows each one's output when it ends.

# Time the PC was asleep doesn't count towards a step's limit. $Clock: @{ At } from the last look, a moment ago;
# a jump of over a minute since then was sleep, and moves the start of the steps running ($Execs) by as much. So does a
# jump back: the clock was changed, or summer time ended.
function Update-StepClock([hashtable]$Clock, $Execs) {
    $now = Get-Date
    $gap = $now - $Clock.At
    if ($gap.TotalSeconds -gt 60 -or $gap.TotalSeconds -lt 0) { foreach ($x in $Execs) { $x.TryStart += $gap } }
    $Clock.At = $now
}

# Starts a step (one try). $Echo: show its output as it comes.
function New-StepExec([hashtable]$Step, [string]$Log, [bool]$Echo) {
    $out = New-Object 'System.Management.Automation.PSDataCollection[psobject]'
    @{
        Step = $Step; Name = $Step.Name; Log = $Log; Echo = $Echo; Out = $out
        Exec = Start-StepRunspace $Step $out; TryStart = Get-Date
        Seen = 0; Warned = $false; Note = $null; Trends = @(); Status = $null
        Lines = New-Object 'System.Collections.Generic.List[string]'
    }
}

# Takes in the step's new output lines: notes, trends and script errors are noted; the rest is
# kept, logged (without spinner and progress-bar lines) and shown if the step echoes.
function Read-StepOutput([hashtable]$X) {
    while ($X.Seen -lt $X.Out.Count) {
        $line = [string]$X.Out[$X.Seen]; $X.Seen++
        if ($line -match '^##note: (.*)$') { $X.Note = $Matches[1]; continue }   # from Set-StepNote
        if ($line -eq '##error') { $X.Warned = $true; continue }                  # a script error
        if ($line -match '^##trend: ([^|]*)\|([^|]*)\|(.*)$') {                   # from Set-StepTrend
            $X.Trends += [pscustomobject]@{ Measure = $Matches[1]; Item = $Matches[2]; Value = $Matches[3] }
            continue
        }
        if ($X.Echo) { Write-Host $line }
        $X.Lines.Add($line)
        if (-not (Test-ProgressLine $line)) { Write-Log $X.Log $line }
        if ($line -match '(?i)(^|[\s:])warn(ing)?\b' -and -not (Test-IgnoredWarning $line)) { $X.Warned = $true }
    }
}

# Spinner and progress-bar lines, kept out of the log and the report.
function Test-ProgressLine([string]$Line) { $Line -match '^\s*[-\\|/]?\s*$' -or $Line -match "[$([char]0x2588)$([char]0x2592)]" }

# Ends a step's try: stops it if it timed out or you asked to stop ($KillChildren: also the
# programs it started - with checks running side by side, only when the whole run stops), else
# collects its end. Sets and returns its status.
function Complete-StepExec([hashtable]$X, [bool]$TimedOut, [bool]$Stopped, [int]$Timeout, [bool]$KillChildren = $true) {
    $cleanUp = $true
    if ($TimedOut -or $Stopped) {
        $stop = $X.Exec.PowerShell.BeginStop($null, $null)
        if ($KillChildren) { Stop-ChildProcesses }
        # If the step won't stop (e.g. stuck inside Windows), leave it behind and move on.
        $cleanUp = $stop.AsyncWaitHandle.WaitOne(30000)
        Read-StepOutput $X
        $X.Status = if ($Stopped) { 'FAILED (stopped by you)' } else { "FAILED (timed out after $Timeout min)" }
    } else {
        try {
            [void]$X.Exec.PowerShell.EndInvoke($X.Exec.Handle)
            Read-StepOutput $X
            $code = $X.Exec.Runspace.SessionStateProxy.GetVariable('LASTEXITCODE')
            if ($code -and $code -ne 0) { throw "exit code $code" }
            $X.Status = if ($X.Warned) { 'OK (warnings)' } else { 'OK' }
        } catch {
            Read-StepOutput $X
            $err = $_.Exception
            while ($err -is [System.Management.Automation.MethodInvocationException] -and $err.InnerException) { $err = $err.InnerException }
            $X.Status = "FAILED ($($err.Message))"
            $X.Lines.Add($err.Message)
        }
    }
    if ($cleanUp) { $X.Exec.PowerShell.Dispose(); $X.Exec.Runspace.Dispose() }
    else { $Run.LeftBehind = $true }   # update.ps1 then ends itself for good
    $X.Status
}

# Whether a failed try is worth one more: what looks like a network error (Test-NetworkFailure),
# unless RetryOnNetworkError is off or the step failed the same way in its last runs.
function Test-RetryWorthy([hashtable]$X, [bool]$TimedOut, [bool]$Stopped) {
    $repeated = if ($Run.Repeated) { $Run.Repeated[$X.Name] }
    -not $repeated -and -not $TimedOut -and -not $Stopped -and "$($X.Status)" -like 'FAILED*' -and
        $Run.Settings.RetryOnNetworkError -and (Test-NetworkFailure $X.Lines)
}

# Records a step's result in $Run.Results (its note in $Run.Notes, its minutes in $Run.Minutes, the
# last 200 lines of its output in $Run.Output for the report), logs it and shows it.
function Save-StepResult([hashtable]$X, [datetime]$Start, [int]$Attempt) {
    $name = $X.Name; $status = $X.Status; $note = $X.Note
    if ($Attempt -gt 1 -and $status -like 'OK*') { $note = "$(if ($note) { "$note " })(worked on the second try)".Trim() }
    $Run.Results[$name] = $status
    # Failing the same way yet again: the summary points at the cause.
    $repeated = if ($Run.Repeated) { $Run.Repeated[$name] }
    if ($repeated -and $status -eq $repeated.Status -and $null -ne $Run.Stuck) {
        $Run.Stuck[$name] = @{ Status = $status; Count = $repeated.Count + 1; Cause = (Get-FailureCause @($X.Lines.ToArray()) $status) }
    }
    # A side-by-side check is recorded after its whole group, so its own end time is kept in $X.End.
    $end = if ($X.End) { $X.End } else { Get-Date }
    $mins = [math]::Round(($end - $Start).TotalMinutes, 1)
    Set-RunViewStep $name $status $note
    $Run.Minutes[$name] = $mins
    if ($note) { $Run.Notes[$name] = $note; Write-Log $X.Log "Note: $note" }
    if ($null -ne $Run.Trends) { foreach ($t in $X.Trends) { $Run.Trends.Add($t) } }
    $lines = @(Add-WarningAges $name @($X.Lines.ToArray() | Where-Object { -not (Test-ProgressLine $_) }))
    if ($null -ne $Run.Output) { $Run.Output[$name] = [string[]]@($lines | Select-Object -Last 200) }
    foreach ($l in $lines) { if ($l -like 'WARNING:*(still there since *') { Write-Host "  $($l -replace '^WARNING:\s*', '')" -ForegroundColor Yellow } }
    Write-Host "$status$(if ($note) { " - $note" })" -ForegroundColor (Get-StatusColor $status)
    Write-Log $X.Log "----- Result: $status (took $mins min) -----"
    Write-Log $X.Log ""
}

# Prints a step's heading and starts its log for today; returns the log's path.
function Start-StepLog([hashtable]$Step, [datetime]$Start) {
    $log = Get-LogFile $Step.Name
    Write-Host ""
    Write-Host "=== $($Step.Name) ===" -ForegroundColor Cyan
    Write-Log $log "===== Run started $($Start.ToString('yyyy-MM-dd HH:mm:ss')) ====="
    $log
}

# Runs one step: shows its output, writes it to the step's log for today, stops it after its
# time limit, and records the result (Save-StepResult). A step that fails with what looks like a
# network error gets one more try after NetworkRetryDelaySeconds (Test-RetryWorthy), unless $NoRetry.
function Invoke-Step([hashtable]$Step, [switch]$NoRetry) {
    $start   = Get-Date
    $timeout = Get-StepTimeout $Step
    $log     = Start-StepLog $Step $start
    # Failed the same way in its last runs (Get-RepeatedFailures): no second try this time.
    $repeated = if ($Run.Repeated) { $Run.Repeated[$Step.Name] }
    if ($repeated) { Write-Host "This step failed the same way in each of its last $($repeated.Count) runs ($($repeated.Status)) - it gets no second try this time." -ForegroundColor Yellow }

    for ($attempt = 1; ; $attempt++) {
        $x = New-StepExec $Step $log $true
        # Until the step ends, its time is up, or you ask to stop the run (the menu's or tray's "Stop the run").
        $timedOut = $false; $stopped = $false; $checked = Get-Date; $clock = @{ At = $checked }
        while (-not $x.Exec.Handle.IsCompleted) {
            Read-StepOutput $x
            Update-StepClock $clock @($x)
            if (((Get-Date) - $x.TryStart).TotalMinutes -ge $timeout) { $timedOut = $true; break }
            if ([math]::Abs(((Get-Date) - $checked).TotalSeconds) -ge 1) {
                $checked = Get-Date
                if (Test-StopRequested) { $stopped = $true; break }
            }
            Start-Sleep -Milliseconds 200
        }
        if ($stopped) { Write-Host 'You asked to stop the run - stopping this step.' -ForegroundColor Yellow }
        elseif ($timedOut) { Write-Host "Step took longer than $timeout min - stopping it." -ForegroundColor Red }
        [void](Complete-StepExec $x $timedOut $stopped $timeout)

        if ($attempt -gt 1 -or $NoRetry -or -not (Test-RetryWorthy $x $timedOut $stopped)) { break }
        $delay = [int]$Run.Settings.NetworkRetryDelaySeconds
        Write-Host "That looks like a network problem - trying again in $delay seconds." -ForegroundColor Yellow
        Write-Log $log "----- $($x.Status); looks like a network problem, trying again in $delay s -----"
        if (Wait-UnlessStopped $delay) { break }
    }
    Save-StepResult $x $start $attempt
}

# Runs checks side by side, at most $MaxAtOnce at a time, in place of one after another: each one's
# output is kept and shown in one piece when it ends (written to its log as it comes). Each has
# its own time limit; "Stop the run" stops them all. The results are recorded in the steps' order.
# One that fails with what looks like a network error runs again on its own (Invoke-Step).
# $OnStart: called with each step as it starts (for the run's progress).
function Invoke-StepGroup([hashtable[]]$Steps, [int]$MaxAtOnce = 4, [scriptblock]$OnStart = $null) {
    $MaxAtOnce = [math]::Max(1, $MaxAtOnce)
    Write-Host ""
    Write-Host "Running $($Steps.Count) checks, $MaxAtOnce at a time..." -ForegroundColor Cyan
    $queue = New-Object 'System.Collections.Generic.Queue[hashtable]'
    foreach ($s in $Steps) { $queue.Enqueue($s) }
    $running = New-Object 'System.Collections.Generic.List[hashtable]'
    $done = @{}
    $stopped = $false; $anyTimedOut = $false; $checked = Get-Date; $clock = @{ At = $checked }
    while ($queue.Count -or $running.Count) {
        # Start more while there's room (none after "Stop the run").
        while (-not $stopped -and $queue.Count -and $running.Count -lt $MaxAtOnce) {
            $s = $queue.Dequeue()
            if ($OnStart) { & $OnStart $s }
            $start = Get-Date
            $log = Get-LogFile $s.Name
            Write-Log $log "===== Run started $($start.ToString('yyyy-MM-dd HH:mm:ss')) ====="
            $x = New-StepExec $s $log $false
            $x.Start = $start; $x.Timeout = Get-StepTimeout $s
            $running.Add($x)
        }
        if ([math]::Abs(((Get-Date) - $checked).TotalSeconds) -ge 1) {
            $checked = Get-Date
            if (-not $stopped -and (Test-StopRequested)) {
                $stopped = $true
                Write-Host 'You asked to stop the run - stopping the checks.' -ForegroundColor Yellow
                $queue.Clear()   # those not started don't start
                Stop-ChildProcesses
            }
        }
        Update-StepClock $clock $running
        foreach ($x in @($running)) {
            Read-StepOutput $x
            $timedOut = ((Get-Date) - $x.TryStart).TotalMinutes -ge $x.Timeout
            if (-not ($x.Exec.Handle.IsCompleted -or $timedOut -or $stopped)) { continue }
            $timedOut = $timedOut -and -not $x.Exec.Handle.IsCompleted
            if ($timedOut) { $anyTimedOut = $true }
            [void](Complete-StepExec $x $timedOut ($stopped -and -not $x.Exec.Handle.IsCompleted) $x.Timeout $false)
            $x.Retry = Test-RetryWorthy $x $timedOut $false
            $x.End = Get-Date
            [void]$running.Remove($x)
            $done[$x.Name] = $x
            if (-not $x.Retry) { Set-RunViewStep $x.Name $x.Status "$($x.Note)" }
            # Its output in one piece, as if it had run alone.
            Write-Host ""
            Write-Host "=== $($x.Name) ===" -ForegroundColor Cyan
            foreach ($line in $x.Lines) { Write-Host $line }
            if ($timedOut) { Write-Host "Step took longer than $($x.Timeout) min - stopped it." -ForegroundColor Red }
            if ($x.Retry) { Write-Host 'That looks like a network problem - it runs again on its own after the others.' -ForegroundColor Yellow }
            else { Write-Host "$($x.Status)$(if ($x.Note) { " - $($x.Note)" })" -ForegroundColor (Get-StatusColor $x.Status) }
        }
        if ($running.Count) { Start-Sleep -Milliseconds 200 }
    }
    # What a check that ran out of time had started goes on without it. (Not before: it can't be told from the others' programs.)
    if ($anyTimedOut) { Stop-ChildProcesses }
    # Recorded in the steps' order; the ones that didn't start (stopped) aren't run at all.
    foreach ($s in $Steps) {
        $x = $done[$s.Name]
        if (-not $x) { $Run.Skipped[$s.Name] = 'stopped by you'; Set-RunViewStep $s.Name 'skipped' 'stopped by you'; continue }
        if ($x.Retry) {
            Write-Log $x.Log "----- $($x.Status); looks like a network problem, trying again on its own -----"
            if (-not (Wait-UnlessStopped ([int]$Run.Settings.NetworkRetryDelaySeconds))) { Invoke-Step $s -NoRetry; continue }
        }
        Save-StepResult $x $x.Start 1 6>$null   # its result was shown when it ended
    }
}
