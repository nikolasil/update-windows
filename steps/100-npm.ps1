# Updates global npm packages, then npm itself - but only to a version that supports the installed
# Node.js (a new npm major usually drops older Node.js lines), and not when the Node.js step failed.
# Packages in KeepPackages (npm too) are left as they are.
@{
    Name     = 'npm global packages'
    Phase = 'update'; After = 'winget apps', 'Chocolatey packages', 'Node.js'
    Requires = 'npm'
    Run      = {
        # npm update -g reinstalls every global package even when none is outdated, so ask first.
        # npm itself is handled below. If the list can't be read, update anyway.
        $json = npm outdated -g --json 2>$null | Out-String
        $global:LASTEXITCODE = 0   # npm outdated exits with 1 when something is outdated
        # With nothing outdated it prints {}; no output or an "error" entry means it failed.
        $list = try { if ($json.Trim()) { $json | ConvertFrom-Json } } catch { $null }
        $known = $null -ne $list -and -not $list.error
        $all = @(if ($known) { $list.PSObject.Properties | Where-Object { $_.Name -ne 'npm' } })
        $all | Where-Object { Test-KeptPackage $_.Name } | ForEach-Object { Write-Host "Keeping $($_.Name) $($_.Value.current) (KeepPackages)." }
        $toUpdate = @($all | Where-Object { -not (Test-KeptPackage $_.Name) })
        $outdated = @($toUpdate | ForEach-Object { "$($_.Name) $($_.Value.current) -> $($_.Value.latest)" })

        # The list can't be read, and some must keep their version: everything installed but those, by name.
        $installed = $null
        if (-not $known -and @(Get-KeptPackages).Count) {
            $ls = try { npm ls -g --depth=0 --json 2>$null | Out-String | ConvertFrom-Json } catch { $null }
            $global:LASTEXITCODE = 0
            $installed = @(if ($ls.dependencies) { $ls.dependencies.PSObject.Properties | ForEach-Object Name | Where-Object { $_ -ne 'npm' -and -not (Test-KeptPackage $_) } })
        }

        if ($null -ne $installed -and -not $installed.Count) {
            Write-Warning "npm couldn't list the outdated packages, so none were updated (the settings keep some on their version)."
            $note = "the list couldn't be read"
        } elseif ($known -and -not $outdated.Count) {
            Write-Host 'All global npm packages are up to date.'
            $note = 'nothing to update'
        } else {
            $outdated | ForEach-Object { Write-Host "  $_" }
            # Only the outdated ones, when known (so the kept ones stay); otherwise all of them.
            $names = @(if ($installed) { $installed } else { $toUpdate | ForEach-Object Name })
            npm update -g @names
            if ($LASTEXITCODE -ne 0) { return }
            $note = if ($outdated.Count) { "$($outdated.Count) updated" } else { 'packages updated' }
        }

        if (Test-KeptPackage 'npm') {
            Write-Host 'Keeping npm itself as it is (KeepPackages).'
            Set-StepNote $note
            return
        }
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
        $outdated = @(if ($json.Trim()) { ($json | ConvertFrom-Json).PSObject.Properties | Where-Object { -not (Test-KeptPackage $_.Name) } | ForEach-Object { "$($_.Name) $($_.Value.current) -> $($_.Value.latest)" } })
        $outdated | ForEach-Object { Write-Host "  $_" }
        $npmNow = (npm -v).Trim(); $npmLatest = "$(npm view npm@latest version 2>$null)".Trim()
        $global:LASTEXITCODE = 0
        $note = if ($outdated.Count) { "$($outdated.Count) available" } else { 'up to date' }
        if ($npmLatest -and $npmLatest -ne $npmNow -and -not (Test-KeptPackage 'npm') -and -not ($outdated -like 'npm *')) { $note += ", npm $npmNow -> $npmLatest" }
        Set-StepNote $note
    }
}
