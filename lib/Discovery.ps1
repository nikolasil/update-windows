# Notices things on the PC that could be updated but have no step yet (see lib\KnownTools.ps1),
# drafts a ready-to-use step file for each in suggested-steps\, and remembers which ones you've
# already been told about so the notification only mentions new ones.
# Uses $Run (created in update.ps1) for Settings and LogRoot.

$KnownToolsPath = Join-Path $PSScriptRoot 'KnownTools.ps1'

# Known tools that are on this PC, have no step with the same name, and aren't ignored in settings.
function Find-StepSuggestions($Steps) {
    $existing = @($Steps | ForEach-Object { $_.Name })
    $ignored  = @($Run.Settings.IgnoredSuggestions | Where-Object { $_ })
    foreach ($tool in @(& $KnownToolsPath)) {
        if ($existing -contains $tool.Name) { continue }
        if ($ignored | Where-Object { $tool.Name -like "*$_*" }) { continue }
        $found = if ($tool.Detect) {
            try { [bool](& $tool.Detect) } catch { $false }
        } else {
            -not (@($tool.Requires) | Where-Object { -not (Test-Tool $_) })
        }
        if ($found) { $tool }
    }
}

# Text of a step file for a known tool, in the same format as the files in steps\.
function New-StepFileText([hashtable]$Tool) {
    $lines = @(
        "# Suggested by update.ps1 on $(Get-Date -Format 'yyyy-MM-dd'): $($Tool.Name) was found on this PC."
        '# To use it, move this file into the steps\ folder (check the commands first).'
    )
    if ($Tool.Note) { $lines += "# Note: $($Tool.Note)" }
    $lines += '@{'
    $lines += "    Name     = '$($Tool.Name -replace "'", "''")'"
    if ($Tool.Requires) { $lines += "    Requires = $((@($Tool.Requires) | ForEach-Object { "'$_'" }) -join ', ')" }
    $lines += '    Run      = {'
    $lines += ($Tool.Run.Trim() -split "`r?`n" | ForEach-Object { if ($_) { "        $_" } else { '' } })
    $lines += '    }'
    $lines += '}'
    $lines -join "`r`n"
}

# File names for the drafts: numbered after the last updating step (health checks are 800-899,
# disk cleanup is 900).
function Get-SuggestedFileNames($Steps, $Suggestions) {
    $numbers = @($Steps | ForEach-Object { if ($_.File -match '^(\d+)-') { [int]$Matches[1] } } | Where-Object { $_ -lt 800 })
    $next = [int](10 * [math]::Floor((($numbers | Measure-Object -Maximum).Maximum) / 10) + 10)
    foreach ($s in $Suggestions) {
        $slug = ($s.Name.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
        '{0:D3}-{1}.ps1' -f $next, $slug
        $next += 10
    }
}

# Rewrites suggested-steps\ (drafts + README.md) and returns the suggestions not reported before.
function Update-StepSuggestions([string]$Folder, $Steps, $Suggestions) {
    if (Test-Path -LiteralPath $Folder) { Remove-Item -LiteralPath $Folder -Recurse -Force }
    $seenFile = Join-Path $Run.LogRoot 'suggestions-seen.txt'
    $seen = @(if (Test-Path -LiteralPath $seenFile) { Get-Content -LiteralPath $seenFile })
    if (-not $Suggestions.Count) { return @() }

    New-Item -ItemType Directory -Force -Path $Folder | Out-Null
    $names = @(Get-SuggestedFileNames $Steps $Suggestions)
    $readme = @(
        '# Suggested steps'
        ''
        "update.ps1 found these on the PC ($(Get-Date -Format 'yyyy-MM-dd')). Nothing updates them yet."
        ''
        'To add one: check the file, then move it into the `steps\` folder. It runs from the next run on.'
        'To stop a suggestion: add its name to `IgnoredSuggestions` in settings.psd1.'
        'This folder is rewritten on every run, so move files out before editing them.'
        ''
        '| Step | Draft file | Note |'
        '|---|---|---|'
    )
    for ($i = 0; $i -lt $Suggestions.Count; $i++) {
        $s = $Suggestions[$i]
        Set-Content -LiteralPath (Join-Path $Folder $names[$i]) -Value (New-StepFileText $s) -Encoding UTF8
        $readme += "| $($s.Name) | ``$($names[$i])`` | $($s.Note -replace '\|', '\|') |"
    }
    Set-Content -LiteralPath (Join-Path $Folder 'README.md') -Value $readme -Encoding UTF8

    $new = @($Suggestions | Where-Object { $seen -notcontains $_.Name })
    if ($new.Count) {
        New-Item -ItemType Directory -Force -Path $Run.LogRoot | Out-Null
        Add-Content -LiteralPath $seenFile -Value ($new | ForEach-Object { $_.Name }) -Encoding UTF8
    }
    $new
}
