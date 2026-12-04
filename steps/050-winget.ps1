# Upgrades every app winget knows about. Packages that fail only because another
# installation was running (exit code 1618) are retried up to 3 times, a minute apart.
# Packages in WingetExclude (settings.psd1) are pinned for the run so they are left alone.
# Some installers report an error although they did update (Logi Options+ exits with 1008): a
# package that failed but is at the new version afterwards counts as updated.
@{
    Name     = 'winget apps'
    Requires = 'winget'
    Run      = {
        $wingetArgs = Get-WingetArgs
        $pinned = @(Add-WingetExclusions)
        try {
            winget upgrade --all --include-unknown @wingetArgs | Tee-Object -Variable out
        } finally { Remove-WingetExclusions $pinned }
        $code = $LASTEXITCODE
        $installed = Measure-Match $out 'Successfully installed'
        if ($code -eq 0) {
            if ($installed) { Set-StepNote "$installed updated" } else { Set-StepNote 'nothing to update' }
            return
        }

        # Which packages failed, and which of those failed only because of 1618.
        $failed = @(); $busy = @(); $current = $null; $target = @{}
        foreach ($line in $out) {
            if ($line -match '^\(\d+/\d+\) Found .* \[(.+)\](?: Version (\S+))?') { $current = $Matches[1]; $target[$current] = $Matches[2] }
            elseif ($line -match 'Installer failed with exit code: (-?\d+)' -and $current) {
                $failed += $current
                if ($Matches[1] -eq '1618') { $busy += $current }
            }
        }

        $stillFailing = @($failed | Where-Object { $busy -notcontains $_ })
        foreach ($id in $busy) {
            $ok = $false
            for ($try = 1; $try -le 3 -and -not $ok; $try++) {
                Write-Host "Another installation was in progress - retrying $id in 60 s (attempt $try of 3)..."
                Start-Sleep -Seconds 60
                winget upgrade --id $id --exact @wingetArgs
                $ok = ($LASTEXITCODE -eq 0)
            }
            if ($ok) { $installed++ } else { $stillFailing += $id }
        }

        # Is a package that failed at the new version anyway? (winget list shows the version installed.)
        $reportedOnly = @()
        foreach ($id in @($stillFailing)) {
            $v = $target[$id]
            if (-not $v) { continue }
            $listed = @(winget list --id $id --exact --accept-source-agreements --disable-interactivity 2>$null)
            if (@($listed -match "(^|\s)$([regex]::Escape($id))\s+$([regex]::Escape($v))(\s|$)").Count) {
                Write-Host "$id's installer reported an error, but $v is installed - counted as updated."
                $reportedOnly += $id
            }
        }
        if ($reportedOnly.Count) {
            $installed += $reportedOnly.Count
            $stillFailing = @($stillFailing | Where-Object { $reportedOnly -notcontains $_ })
        }

        # Succeed only if every failure was a 1618 that a retry fixed, or an error the installer
        # reported although it updated.
        if ($failed.Count -and -not $stillFailing.Count) {
            if ($busy.Count) { Write-Host 'All retried packages installed.' }
            Set-StepNote "$installed updated$(if ($reportedOnly.Count) { " ($($reportedOnly -join ', '): the installer reported an error, but it's at the new version)" })"
            $global:LASTEXITCODE = 0
        } else {
            if ($stillFailing.Count) { Write-Host "Still failing: $($stillFailing -join ', ')" }
            Set-StepNote "$installed updated, failed: $(if ($stillFailing.Count) { $stillFailing -join ', ' } else { 'see log' })"
            $global:LASTEXITCODE = $code
        }
    }
    Check    = {
        winget upgrade --include-unknown --accept-source-agreements --disable-interactivity | Tee-Object -Variable out
        $global:LASTEXITCODE = 0
        $n = 0
        foreach ($line in $out) { if ($line -match '^(\d+) upgrades? available') { $n += [int]$Matches[1] } }
        $excluded = @($Settings.WingetExclude | Where-Object { $_ })
        Set-StepNote "$(if ($n) { "$n available" } else { 'up to date' })$(if ($excluded.Count) { " (WingetExclude leaves out $($excluded.Count))" })"
    }
}
