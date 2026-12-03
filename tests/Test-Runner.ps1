# Checks the step runner and step files without updating anything (no admin needed).
# Run:  powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Runner.ps1
# Exits with 1 if any check fails.

$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'lib\StepHelpers.ps1')
. (Join-Path $root 'lib\Session.ps1')
. (Join-Path $root 'lib\Logging.ps1')
. (Join-Path $root 'lib\Runner.ps1')
. (Join-Path $root 'lib\Discovery.ps1')

$failures = 0
function Assert([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "  pass  $What" -ForegroundColor Green }
    else { Write-Host "  FAIL  $What" -ForegroundColor Red; $script:failures++ }
}

$temp = Join-Path ([IO.Path]::GetTempPath()) "update-windows-tests-$PID"
$Run = @{
    LogRoot  = Join-Path $temp 'logs'
    Today    = 'test'
    Month    = 'test'
    Settings = Read-Settings (Join-Path $root 'settings.psd1')
    Only     = @()
    Skip     = @()
    Results  = [ordered]@{}
    Notes    = @{}
}
$Settings = $Run.Settings
$Run.Settings.StepTimeouts = @{ 'Hang' = 0.1 }

Write-Host "`nSyntax of every .ps1 file"
foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1) {
    $tok = $null; $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tok, [ref]$errs)
    Assert ($errs.Count -eq 0) "$($f.FullName.Substring($root.Length + 1)) parses"
}

Write-Host "`nSettings and step files"
Assert ($Settings.Count -eq (Get-DefaultSettings).Count) 'settings.psd1 has no unknown settings'
$steps = @(Get-StepDefinitions (Join-Path $root 'steps'))
Assert ($steps.Count -ge 15) "step files load ($($steps.Count) steps)"
$names = @($steps | ForEach-Object Name)
Assert (($names | Select-Object -Unique).Count -eq $names.Count) 'step names are unique'
Assert ($names[0] -eq 'Restore point' -and $names[-1] -eq 'Disk cleanup') 'restore point runs first, disk cleanup last'
Assert ((Get-StepTimeout ($steps | Where-Object Name -eq 'Windows Update')) -eq 180) 'a step can set its own time limit'

Write-Host "`nStep selection"
$Run.Only = @('pip'); $Run.Skip = @('3.12')
Assert (Test-StepSelected 'pip (Python 3.15)') '-Only pip selects pip (Python 3.15)'
Assert (-not (Test-StepSelected 'pip (Python 3.12)')) '-Skip 3.12 leaves out pip (Python 3.12)'
Assert (-not (Test-StepSelected 'winget apps')) '-Only pip leaves out winget apps'
$Run.Only = @(); $Run.Skip = @()
Assert ((Split-StepPatterns @('winget, pip', 'docker')).Count -eq 3) '"-Only a,b" is split on commas'
Assert ((Get-StepSkipReason @{ Name = 'x'; Requires = 'no-such-tool-xyz'; Run = {} }) -like '*not installed') 'missing tool leaves a step out'
Assert ((Get-StepSkipReason @{ Name = 'x'; When = { $false }; Run = {} }) -like '*settings') 'When = false leaves a step out'

Write-Host "`nRunning steps"
$quiet = { param($s) Invoke-Step $s 6>&1 | Out-Null }   # hide the step output
& $quiet @{ Name = 'Ok';      Run = { 'hello'; cmd /c 'exit 0'; Set-StepNote 'did a thing' } }
& $quiet @{ Name = 'Warn';    Run = { Write-Warning 'odd' } }
& $quiet @{ Name = 'Exit';    Run = { cmd /c 'exit 3' } }
& $quiet @{ Name = 'Throw';   Run = { throw 'boom' } }
& $quiet @{ Name = 'Vars';    Variables = @{ X = 42 }; Run = { if ($X -ne 42 -or -not $Settings -or -not (Test-Tool cmd)) { throw 'missing' } } }
& $quiet @{ Name = 'Hang';    Run = { ping -n 60 127.0.0.1 | Out-Null } }
$r = $Run.Results
Assert ($r['Ok'] -eq 'OK' -and $Run.Notes['Ok'] -eq 'did a thing') 'a normal step is OK and its note is kept'
Assert ($r['Warn'] -eq 'OK (warnings)') 'a warning makes the step yellow'
Assert ($r['Exit'] -eq 'FAILED (exit code 3)') 'a non-zero exit code fails the step'
Assert ($r['Throw'] -eq 'FAILED (boom)') 'an error fails the step with its message'
Assert ($r['Vars'] -eq 'OK') 'steps see their Variables, $Settings and the helpers'
Assert ($r['Hang'] -like 'FAILED (timed out*') 'a step that hangs is stopped at its time limit'
Assert (-not (Get-Process ping -ErrorAction SilentlyContinue)) "the hung step's program was killed"
Assert ((Get-Content (Get-LogFile 'Ok')) -contains 'hello') 'step output is written to its log'

Write-Host "`nSuggesting new steps"
$known = @(& (Join-Path $root 'lib\KnownTools.ps1'))
Assert (-not ($known | Where-Object { -not $_.Name -or -not $_.Run -or -not ($_.Requires -or $_.Detect) })) "every known tool has Name, Run and Requires or Detect ($($known.Count) tools)"
$Run.Settings.IgnoredSuggestions = @()
Assert (-not (Find-StepSuggestions $steps | Where-Object { $names -contains $_.Name })) 'tools that already have a step are not suggested'
$draftErrors = @()
foreach ($k in $known) {
    $tok = $null; $errs = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput((New-StepFileText $k), [ref]$tok, [ref]$errs)
    if ($errs.Count) { $draftErrors += $k.Name }
}
Assert (-not $draftErrors.Count) "every drafted step file parses $(if ($draftErrors) { "(not: $($draftErrors -join ', '))" })"

# A fake catalog: one tool present, one missing, one ignored, one that already has a step.
$fakeCatalog = Join-Path $temp 'FakeTools.ps1'
Set-Content $fakeCatalog -Value @'
@{ Name = 'Fake present'; Requires = 'cmd'; Run = "cmd /c echo hi`nSet-StepNote 'ok'" }
@{ Name = 'Fake missing'; Requires = 'no-such-tool-xyz'; Run = 'x' }
@{ Name = 'Fake ignored'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'Winget apps'; Requires = 'cmd'; Run = 'x' }
@{ Name = 'Fake detected'; Detect = { $true }; Run = 'x' }
'@
$realCatalog = $KnownToolsPath; $KnownToolsPath = $fakeCatalog
$Run.Settings.IgnoredSuggestions = @('ignored')
$found = @(Find-StepSuggestions $steps | ForEach-Object Name)
Assert (($found -join ',') -eq 'Fake present,Fake detected') "only present, not-ignored, step-less tools are suggested (got: $($found -join ', '))"

$folder = Join-Path $temp 'suggested-steps'
$sugg = @(Find-StepSuggestions $steps)
$new1 = @(Update-StepSuggestions $folder $steps $sugg)
$new2 = @(Update-StepSuggestions $folder $steps $sugg)
Assert ($new1.Count -eq 2 -and $new2.Count -eq 0) 'only suggestions not seen before count as new'
$draft = Get-ChildItem $folder -Filter '*fake-present.ps1'
Assert ([bool]$draft -and $draft.Name -match '^\d{3}-' -and [int]$draft.Name.Substring(0, 3) -lt 900) "draft gets a step number before disk cleanup ($($draft.Name))"
Assert (Test-Path (Join-Path $folder 'README.md')) 'suggested-steps\README.md is written'
$def = & $draft.FullName
Assert ($def.Name -eq 'Fake present' -and $def.Requires -eq 'cmd' -and $def.Run -is [scriptblock]) 'a draft loads as a valid step'
& $quiet $def
Assert ($Run.Results['Fake present'] -eq 'OK' -and $Run.Notes['Fake present'] -eq 'ok') 'a draft runs as a step'
[void](Update-StepSuggestions $folder $steps @())
Assert (-not (Test-Path $folder)) 'the folder is removed when nothing is left to suggest'
$KnownToolsPath = $realCatalog

Remove-Item -Recurse -Force $temp -ErrorAction SilentlyContinue
Write-Host ""
if ($failures) { Write-Host "$failures check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host 'All checks passed.' -ForegroundColor Green
