# Updates global npm packages, then npm itself - but only to a version that supports the installed
# Node.js (a new npm major usually drops older Node.js lines), and not when the Node.js step failed.
@{
    Name     = 'npm global packages'
    Requires = 'npm'
    Run      = {
        npm update -g | Tee-Object -Variable out
        if ($LASTEXITCODE -ne 0) { return }
        $changed = 0
        foreach ($line in $out) { if ($line -match '(added|removed|changed) (\d+) package') { $changed += [int]$Matches[2] } }
        $note = if ($changed) { "$changed package changes" } else { 'nothing to update' }

        if ($Results['Node.js'] -and $Results['Node.js'] -notlike 'OK*') {
            Write-Host "Skipped updating npm itself because the Node.js step failed."
            Set-StepNote $note
            return
        }

        $node   = (node -v).Trim()
        $before = (npm -v).Trim()
        $latest = "$(npm view npm@latest version 2>$null)".Trim()
        $needs  = "$(npm view npm@latest engines.node 2>$null)".Trim()
        $global:LASTEXITCODE = 0
        $fits = if ($needs) { Test-VersionInRange $node $needs } else { $null }

        if (-not $latest) {
            Write-Warning "Couldn't look up the latest npm version - npm itself not updated."
        } elseif ($latest -eq $before) {
            Write-Host "npm $before is the latest."
        } elseif ($fits -eq $false) {
            Write-Host "npm $latest needs Node.js $needs (you have $node) - keeping npm $before."
            $note += ", npm $latest needs a newer Node.js"
        } else {
            if ($null -eq $fits) { Write-Host "Couldn't read npm $latest's Node.js requirement ('$needs') - updating anyway." }
            npm install -g "npm@$latest"
            if ($LASTEXITCODE -ne 0) { return }
            $after = (npm -v).Trim()
            if ($before -ne $after) { $note += ", npm $before -> $after" }
        }
        Set-StepNote $note
    }
    Check    = {
        # npm outdated exits with 1 when something is outdated.
        $json = npm outdated -g --json 2>$null | Out-String
        $global:LASTEXITCODE = 0
        $outdated = @(if ($json.Trim()) { ($json | ConvertFrom-Json).PSObject.Properties | ForEach-Object { "$($_.Name) $($_.Value.current) -> $($_.Value.latest)" } })
        $outdated | ForEach-Object { Write-Host "  $_" }
        $npmNow = (npm -v).Trim(); $npmLatest = "$(npm view npm@latest version 2>$null)".Trim()
        $global:LASTEXITCODE = 0
        $note = if ($outdated.Count) { "$($outdated.Count) available" } else { 'up to date' }
        if ($npmLatest -and $npmLatest -ne $npmNow -and -not ($outdated -like 'npm *')) { $note += ", npm $npmNow -> $npmLatest" }
        Set-StepNote $note
    }
}
