# Shared setup for the *.Tests.ps1 files: dot-source it in each file's BeforeAll.
# Loads every lib\ file and creates $Run, $Settings and $LogRoot like update.ps1 does, with logs in a
# temporary folder ($TestTemp) that Remove-TestFolder deletes in AfterAll.

# Mock bodies and stand-ins run in other scopes, so the state they share with the tests is global
# (and removed again afterwards); stand-ins declare the real commands' parameters without using them.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Shared with mocks')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Stand-ins')]
param()

$RepoRoot = Split-Path $PSScriptRoot -Parent
foreach ($lib in 'StepHelpers', 'Session', 'Settings', 'WindowData', 'Logging', 'Runner', 'Plan', 'Discovery', 'Report', 'Alerts', 'Trends', 'Presence', 'Tray') {
    . (Join-Path $RepoRoot "lib\$lib.ps1")
}

. (Join-Path $PSScriptRoot 'Reference.ps1')

$TestTemp = Join-Path ([IO.Path]::GetTempPath()) "update-windows-tests-$PID-$(Get-Random)"
New-Item -ItemType Directory -Force -Path $TestTemp | Out-Null

function New-TestRun {
    @{
        LogRoot    = Join-Path $TestTemp 'logs'
        Started    = Get-Date
        Today      = 'test'
        Month      = 'test'
        Settings   = Get-DefaultSettings
        Only       = @()
        Skip       = @()
        Unattended = $true
        Results    = [ordered]@{}
        Notes      = @{}
        Minutes    = @{}
        Trends     = New-Object 'System.Collections.Generic.List[object]'
        Output     = @{}
        Skipped    = [ordered]@{}
        Repeated   = @{}
        Stuck      = [ordered]@{}
    }
}
$Run = New-TestRun
# No quiet hours, so the tests pass at any time of day (with the default 22:00-07:00, tests that
# wait for someone to be back hung all night). Tests of the quiet hours set them themselves.
$Run.Settings.QuietHours = ''
$Settings = $Run.Settings
$LogRoot = $Run.LogRoot

# Every step definition in steps\, and one by name.
$AllSteps = @(Get-StepDefinitions (Join-Path $RepoRoot 'steps'))
function Get-TestStep([string]$Name) { $AllSteps | Where-Object { $_.Name -eq $Name } | Select-Object -First 1 }

# Runs a step's Run (or Check) block right here instead of in its own runspace, so Pester mocks of
# the programs it calls (winget, npm, ...) apply. $Vars become variables the block sees, as a step's
# Variables would. Returns its output lines, its note (from Set-StepNote), its measurements (from
# Set-StepTrend: "Measure|Item" -> value) and the final exit code.
function Invoke-StepBody([hashtable]$Step, [hashtable]$Vars = @{}, [switch]$Check) {
    foreach ($k in $Vars.Keys) { Set-Variable -Name $k -Value $Vars[$k] }
    if ($global:FakeCalls) { $global:FakeCalls.Clear() }   # see Steps.Tests.ps1
    $global:LASTEXITCODE = 0
    $block = if ($Check) { $Step.Check } else { $Step.Run }
    $out = @(& ([scriptblock]::Create($block.ToString())) *>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.WarningRecord]) { "WARNING: $($_.Message)" } else { "$_" } })
    $notes = @($out | Where-Object { $_ -match '^##note: ' })
    $trends = @{}
    foreach ($t in @($out -match '^##trend: ')) {
        $parts = ($t -replace '^##trend: ', '') -split '\|'
        $trends["$($parts[0])|$($parts[1])"] = [double]$parts[2]
    }
    @{
        Output   = @($out | Where-Object { $_ -notmatch '^##(note|trend): ' })
        Note     = if ($notes.Count) { $notes[-1] -replace '^##note: ', '' } else { $null }
        Trends   = $trends
        ExitCode = $global:LASTEXITCODE
    }
}

# A step in a plan as Get-RunPlan makes them; $More: what else it has (WaitsFor, Gate, Locks, Alone, Usual, and the
# step's own Variables, Requires, ...).
function New-PlanItem([string]$Name, [scriptblock]$Code, [hashtable]$More = @{}) {
    $item = @{ Step = @{ Name = $Name; Run = $Code }; Name = $Name; WaitsFor = @(); Gate = @(); Locks = @{}; Alone = $false; Usual = $null }
    foreach ($k in $More.Keys) { if ($item.ContainsKey($k)) { $item[$k] = $More[$k] } else { $item.Step[$k] = $More[$k] } }
    $item
}

# Loads WPF and Windows Forms, for the windows' code.
function Add-WindowTypes { Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing }

# A colour of lib\Colors.csv, as '#RRGGBB'.
function Get-TestColor([string]$Name, [switch]$Dark) { Import-Csv (Join-Path $RepoRoot 'lib\Colors.csv') | Where-Object Name -eq $Name | ForEach-Object { if ($Dark) { $_.Dark } else { $_.Light } } }

# The code of "Update Windows.exe" (launcher\*.cs) as types: [UpdateWindowsApp.Words] and so on, with the tests' logs.
function Add-AppCode {
    $dll = & (Join-Path $RepoRoot 'installer\Build-Launcher.ps1') -Library -Out (Join-Path $TestTemp 'app.dll')
    [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($dll.FullName))   # (not from the file: that couldn't be deleted)
    [UpdateWindowsApp.App]::Use($RepoRoot, $LogRoot)
}

# An answer for App.Admin and AsAdmin.SameAccount: not a script block, as those can't be asked from another thread.
function New-TestAnswer([bool]$Answer) { [Linq.Expressions.Expression]::Lambda([Func[bool]], [Linq.Expressions.Expression]::Constant($Answer), [Linq.Expressions.ParameterExpression[]]@()).Compile() }

# Waits for a task of that code (an async method), while its window's handlers run, and gives what it gives.
function Wait-App($Task, [int]$Seconds = 20) {
    $until = [datetime]::UtcNow.AddSeconds($Seconds)
    while (-not $Task.IsCompleted) {
        if ([datetime]::UtcNow -gt $until) { throw "The task didn't end in $Seconds seconds." }
        [Windows.Threading.Dispatcher]::CurrentDispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
        [Threading.Thread]::Sleep(5)
    }
    $Task.GetAwaiter().GetResult()
}

# Every text in a panel, from top to bottom.
function Get-TestTexts($Element) {
    if ($Element -is [Windows.Controls.TextBlock]) { return $Element.Text }
    foreach ($c in [Windows.LogicalTreeHelper]::GetChildren($Element)) { if ($c -is [Windows.DependencyObject]) { Get-TestTexts $c } }
}

function Remove-TestFolder { Remove-Item -LiteralPath $TestTemp -Recurse -Force -ErrorAction SilentlyContinue }
