# The steps a run has: the ones in steps\, your own in my-steps\, and the extra ones switched on
# (lib\KnownTools.ps1, the ExtraSteps setting). It also notices tools on this PC whose extra step isn't
# switched on yet, and remembers which ones you've already been told about, so the notification only
# mentions new ones.
# Uses $Run (created in update.ps1) for Settings and LogRoot.

$KnownToolsPath = Join-Path $PSScriptRoot 'KnownTools.ps1'

# The folder for steps of your own: updates of this tool replace steps\ but never touch this one.
$OwnStepsName = 'my-steps'

# Every step of the copy in $Root, in the order they run: by the number their file's name starts with (your own
# without one: with the updates).
function Get-AllSteps([string]$Root) {
    $steps = @(Get-StepDefinitions (Join-Path $Root 'steps'))
    $own = Join-Path $Root $OwnStepsName
    $more = @(if (Test-Path -LiteralPath $own) { Get-StepDefinitions $own | ForEach-Object { $_.Own = "$OwnStepsName\$($_.File)"; $_ } })
    $more += @(Get-ExtraSteps)
    foreach ($s in $more) {
        # Results and logs go by the name, so there's one step of each.
        if (@($steps | ForEach-Object { $_.Name }) -contains $s.Name) {
            if ($s.Own) { Write-Host "$($s.Own): there is a step named '$($s.Name)' already - ignored." -ForegroundColor Yellow }
            continue
        }
        $steps += $s
    }
    $i = 0
    @($steps | ForEach-Object { [pscustomobject]@{ Step = $_; Number = $(if ("$($_.File)" -match '^(\d+)') { [int]$Matches[1] } else { 700 }); At = $i++ } } |
        Sort-Object Number, At | ForEach-Object { $_.Step })
}

# The extra steps that are switched on (ExtraSteps), as step definitions.
function Get-ExtraSteps {
    $on = @($Run.Settings.ExtraSteps | Where-Object { $_ })
    if (-not $on.Count) { return }
    foreach ($tool in @(& $KnownToolsPath)) { if ($on -contains $tool.Name) { ConvertTo-ExtraStep $tool } }
}

function ConvertTo-ExtraStep([hashtable]$Tool) {
    $step = @{ Name = $Tool.Name; Extra = $true; File = '700-extra'; Run = [scriptblock]::Create($Tool.Run) }
    foreach ($k in 'Requires', 'Detect', 'Timeout') { if ($Tool[$k]) { $step[$k] = $Tool[$k] } }
    $step
}

# Known tools that are on this PC, have no step with the same name, and aren't ignored in settings.
function Find-StepSuggestions($Steps) {
    $existing = @($Steps | ForEach-Object { $_.Name })
    $ignored  = @($Run.Settings.IgnoredSuggestions | Where-Object { $_ })
    foreach ($tool in @(& $KnownToolsPath)) {
        if ($existing -contains $tool.Name) { continue }
        if ($ignored | Where-Object { $tool.Name -like "*$_*" }) { continue }
        if (Test-ToolFound $tool) { $tool }
    }
}

# The suggestions that weren't reported before, which are remembered as reported.
function Select-NewSuggestions($Suggestions) {
    $seenFile = Join-Path $Run.LogRoot 'suggestions-seen.txt'
    $seen = @(if (Test-Path -LiteralPath $seenFile) { Get-Content -LiteralPath $seenFile })
    $new = @($Suggestions | Where-Object { $_ -and $seen -notcontains $_.Name })
    if ($new.Count) {
        New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
        Add-Content -LiteralPath $seenFile -Value ($new | ForEach-Object { $_.Name }) -Encoding UTF8
    }
    $new
}

# Makes the folder for your own steps, with a file that says how to write one; returns its path. For an installed
# copy it's in Program Files, where only administrators can change it: steps run as administrator.
function New-OwnStepsFolder([string]$Root) {
    $folder = Join-Path $Root $OwnStepsName
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $how = Join-Path $folder 'How to add a step.txt'
    if (-not (Test-Path -LiteralPath $how)) {
        Set-Content -LiteralPath $how -Encoding UTF8 -Value @'
Steps of your own
=================
Each file in this folder whose name ends in .ps1 is a step of every full run. Updates of
Update Windows leave this folder alone.

Steps run as administrator: only add one that you wrote or that you understand.

An example. Save it as 145-rust.ps1 (the number says when it runs: up to 799 with the updates,
800-899 with the checks, 900 and up with the cleanup):

    @{
        Name     = 'Rust'
        Requires = 'rustup'       # left out on a PC without this program
        Run      = {
            rustup update
            Set-StepNote 'toolchains updated'
        }
    }

Try it alone: Update Windows > Update > tick it under Choose steps > Run only these.
All that a step can have: https://github.com/nikolasil/update-windows#adding-a-step
'@
    }
    $folder
}
