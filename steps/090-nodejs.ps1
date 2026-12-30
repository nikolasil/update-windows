# Moves Node.js to the current LTS release when it is on an older major version.
# Left alone when something else manages it (nvm, Volta, fnm, Scoop), or the settings keep its version.
# (winget only updates within the installed major, e.g. OpenJS.NodeJS.20 stays on 20.x.)
@{
    Name     = 'Node.js'
    Requires = 'node', 'winget'
    When     = { $Settings.UpgradeNodeToLts }
    Run      = {
        $skip = Get-NodeSkipReason
        if ($skip) { Write-Host "Node.js is left as it is: $skip."; Set-StepNote $skip; return }
        $current = [version]((node -v).Trim().TrimStart('v'))
        $lts = $null
        foreach ($line in (winget show --id OpenJS.NodeJS.LTS --exact --accept-source-agreements --disable-interactivity)) {
            if ($line -match '^\s*Version:\s*(\d+(\.\d+)+)') { $lts = [version]$Matches[1]; break }
        }
        if (-not $lts) { throw "couldn't read the latest Node.js LTS version from winget" }

        if ($current.Major -ge $lts.Major) {
            Write-Host "Node.js $current is on the current LTS line ($lts) - nothing to do."
            Set-StepNote "$current (current LTS line)"
            return
        }

        Write-Host "Upgrading Node.js $current -> $lts (LTS)..."
        $wingetArgs = Get-WingetArgs
        winget install --id OpenJS.NodeJS.LTS --exact @wingetArgs
        if ($LASTEXITCODE -ne 0) { return }
        $now = (node -v).Trim().TrimStart('v')
        Write-Host "Node.js is now $now."
        Set-StepNote "$current -> $now"
    }
    Check    = {
        $skip = Get-NodeSkipReason
        if ($skip) { Set-StepNote $skip; return }
        $current = [version]((node -v).Trim().TrimStart('v'))
        $lts = $null
        foreach ($line in (winget show --id OpenJS.NodeJS.LTS --exact --accept-source-agreements --disable-interactivity)) {
            if ($line -match '^\s*Version:\s*(\d+(\.\d+)+)') { $lts = [version]$Matches[1]; break }
        }
        if (-not $lts) { throw "couldn't read the latest Node.js LTS version from winget" }
        Set-StepNote $(if ($current.Major -lt $lts.Major) { "$current -> $lts (LTS) available" } else { "$current (current LTS line)" })
    }
}
