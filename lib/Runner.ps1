# Loading step definitions from steps\ and running them.
# Uses $Run (created in update.ps1) for Settings, Only, Skip, Results and Notes.
#
# A step file returns one or more hashtables:
#   Name      (required) shown in the summary and matched by -Only / -Skip / DisabledSteps
#   Run       (required) scriptblock with the work. It runs in its own runspace, so it only sees
#             $Settings, $Results, $LogRoot, the functions in lib\StepHelpers.ps1 and its own Variables.
#   Requires  commands that must exist, e.g. 'choco'; otherwise the step is left out
#   When      scriptblock; the step is left out when it returns false (e.g. a setting is off)
#   Timeout   minutes before the step is stopped (StepTimeouts in settings.psd1 overrides it)
#   Heavy     $true for a long, battery-hungry step: left out on battery (LightRunOnBattery)
#   Variables hashtable of extra variables to pass into Run (and Check)
#   Check     optional scriptblock for update.cmd -Check: finds what Run would update without
#             changing anything, and says so with Set-StepNote (e.g. '3 available')
# A step fails if Run throws or the last program it ran returned a non-zero exit code.

$StepHelpersPath = Join-Path $PSScriptRoot 'StepHelpers.ps1'

# Reads steps\*.ps1 in file-name order and returns the step definitions they contain.
function Get-StepDefinitions([string]$Directory) {
    foreach ($file in (Get-ChildItem -LiteralPath $Directory -Filter '*.ps1' | Sort-Object Name)) {
        try { $defs = @(& $file.FullName) }
        catch { Write-Host "steps\$($file.Name) couldn't be loaded: $_" -ForegroundColor Red; continue }
        foreach ($d in $defs) {
            if ($d -isnot [hashtable] -or -not $d.Name -or $d.Run -isnot [scriptblock]) {
                Write-Host "steps\$($file.Name): a step needs at least Name and Run - ignored." -ForegroundColor Red
                continue
            }
            if ($d.Check -and $d.Check -isnot [scriptblock]) { $d.Remove('Check') }
            $d.File = $file.Name
            $d
        }
    }
}

# The steps' names in the order they run: what the menu and the settings window offer to pick from.
function Get-StepNames([string]$Root) { [string[]]@(Get-StepDefinitions (Join-Path $Root 'steps') | ForEach-Object { $_.Name }) }

# True when the name matches -Only (if given) and matches neither -Skip nor DisabledSteps.
function Test-StepSelected([string]$Name) {
    $matchesAny = { param($patterns) foreach ($p in $patterns) { if ($p -and $Name -like "*$p*") { return $true } }; $false }
    if ($Run.Only.Count -and -not (& $matchesAny $Run.Only)) { return $false }
    -not (& $matchesAny (@($Run.Skip) + @($Run.Settings.DisabledSteps)))
}

# Why a step won't run, or $null when it will.
function Get-StepSkipReason([hashtable]$Step) {
    if (-not (Test-StepSelected $Step.Name)) { return 'not selected (-Only / -Skip / DisabledSteps)' }
    foreach ($tool in @($Step.Requires)) {
        if ($tool -and -not (Test-Tool $tool)) { return "$tool is not installed" }
    }
    if ($Step.When -and -not (& $Step.When)) { return 'turned off in settings' }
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

# Kills every process this script started (and their children), except console hosts.
function Stop-ChildProcesses {
    $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name)
    $tree = @($PID); $kill = @()
    do {
        $new = @($all | Where-Object { $tree -contains $_.ParentProcessId -and $tree -notcontains $_.ProcessId })
        $tree += $new.ProcessId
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
# tools built on Node (code, npm, ...) print to stderr.
function Test-IgnoredWarning([string]$Line) {
    $Line -match '(?i)DeprecationWarning|--trace-deprecation'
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

# Runs one step: shows its output, writes it to the step's log for today, stops it after its
# time limit, and records the result in $Run.Results (its note in $Run.Notes, its minutes in
# $Run.Minutes, the last 200 lines of its output in $Run.Output for the report).
function Invoke-Step([hashtable]$Step) {
    $name    = $Step.Name
    $log     = Get-LogFile $name
    $start   = Get-Date
    $timeout = Get-StepTimeout $Step
    Write-Host ""
    Write-Host "=== $name ===" -ForegroundColor Cyan
    Write-Log $log "===== Run started $($start.ToString('yyyy-MM-dd HH:mm:ss')) ====="

    # A step that fails with what looks like a network error (Test-NetworkFailure) gets one more
    # try after NetworkRetryDelaySeconds, unless RetryOnNetworkError is off.
    for ($attempt = 1; ; $attempt++) {
        $out  = New-Object 'System.Management.Automation.PSDataCollection[psobject]'
        $exec = Start-StepRunspace $Step $out
        $tryStart = Get-Date

        # Handles new output lines; dot-sourced below so it can update these variables.
        $seen = 0; $warned = $false; $note = $null; $lines = New-Object 'System.Collections.Generic.List[string]'
        $trends = @()
        $drain = {
            while ($seen -lt $out.Count) {
                $line = [string]$out[$seen]; $seen++
                if ($line -match '^##note: (.*)$') { $note = $Matches[1]; continue }   # from Set-StepNote
                if ($line -eq '##error') { $warned = $true; continue }                  # a script error
                if ($line -match '^##trend: ([^|]*)\|([^|]*)\|(.*)$') {                 # from Set-StepTrend
                    $trends += [pscustomobject]@{ Measure = $Matches[1]; Item = $Matches[2]; Value = $Matches[3] }
                    continue
                }
                Write-Host $line
                $lines.Add($line)
                # Keep spinner/progress-bar lines out of the report.
                if ($line -notmatch '^\s*[-\\|/]?\s*$' -and $line -notmatch "[$([char]0x2588)$([char]0x2592)]") { Write-Log $log $line }
                if ($line -match '(?i)(^|[\s:])warn(ing)?\b' -and -not (Test-IgnoredWarning $line)) { $warned = $true }
            }
        }

        # Until the step ends, its time is up, or you ask to stop the run (the menu's or tray's "Stop the run").
        $timedOut = $false; $stopped = $false; $checked = Get-Date
        while (-not $exec.Handle.IsCompleted) {
            . $drain
            if (((Get-Date) - $tryStart).TotalMinutes -ge $timeout) { $timedOut = $true; break }
            if (((Get-Date) - $checked).TotalSeconds -ge 1) {
                $checked = Get-Date
                if (Test-StopRequested) { $stopped = $true; break }
            }
            Start-Sleep -Milliseconds 200
        }

        $cleanUp = $true
        if ($timedOut -or $stopped) {
            if ($stopped) { Write-Host 'You asked to stop the run - stopping this step.' -ForegroundColor Yellow }
            else { Write-Host "Step took longer than $timeout min - stopping it." -ForegroundColor Red }
            $stop = $exec.PowerShell.BeginStop($null, $null)
            Stop-ChildProcesses
            # If the step won't stop (e.g. stuck inside Windows), leave it behind and move on.
            $cleanUp = $stop.AsyncWaitHandle.WaitOne(30000)
            . $drain
            $status = if ($stopped) { 'FAILED (stopped by you)' } else { "FAILED (timed out after $timeout min)" }
        } else {
            try {
                [void]$exec.PowerShell.EndInvoke($exec.Handle)
                . $drain
                $code = $exec.Runspace.SessionStateProxy.GetVariable('LASTEXITCODE')
                if ($code -and $code -ne 0) { throw "exit code $code" }
                $status = if ($warned) { 'OK (warnings)' } else { 'OK' }
            } catch {
                . $drain
                $err = $_.Exception
                while ($err -is [System.Management.Automation.MethodInvocationException] -and $err.InnerException) { $err = $err.InnerException }
                $status = "FAILED ($($err.Message))"
                $lines.Add($err.Message)
            }
        }
        if ($cleanUp) { $exec.PowerShell.Dispose(); $exec.Runspace.Dispose() }

        $retry = $attempt -eq 1 -and -not $timedOut -and -not $stopped -and $status -like 'FAILED*' -and
                 $Run.Settings.RetryOnNetworkError -and (Test-NetworkFailure $lines)
        if (-not $retry) { break }
        $delay = [int]$Run.Settings.NetworkRetryDelaySeconds
        Write-Host "That looks like a network problem - trying again in $delay seconds." -ForegroundColor Yellow
        Write-Log $log "----- $status; looks like a network problem, trying again in $delay s -----"
        Start-Sleep -Seconds $delay
    }
    if ($attempt -gt 1 -and $status -like 'OK*') { $note = "$(if ($note) { "$note " })(worked on the second try)".Trim() }

    $Run.Results[$name] = $status
    $mins = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
    $Run.Minutes[$name] = $mins
    if ($note) { $Run.Notes[$name] = $note; Write-Log $log "Note: $note" }
    if ($null -ne $Run.Trends) { foreach ($t in $trends) { $Run.Trends.Add($t) } }
    if ($null -ne $Run.Output) {
        # Without spinner and progress-bar lines, as in the log.
        $Run.Output[$name] = [string[]]@($lines.ToArray() | Where-Object { $_ -notmatch '^\s*[-\\|/]?\s*$' -and $_ -notmatch "[$([char]0x2588)$([char]0x2592)]" } | Select-Object -Last 200)
    }
    Write-Host "$status$(if ($note) { " - $note" })" -ForegroundColor (Get-StatusColor $status)
    Write-Log $log "----- Result: $status (took $mins min) -----"
    Write-Log $log ""
}
