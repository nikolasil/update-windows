# Checks that Chrome, Edge and Firefox are on the current version. They update themselves, but an
# update only applies after the browser restarts, and sometimes one gets stuck. With UpdateBrowsers
# on, Chrome and Edge's own updaters are started for one that's behind (without opening it); the new
# version is in use at once when the browser is closed, or when it restarts.
# Still a whole version behind afterwards: a warning; a newer patch of the same version: a note.
@{
    Name  = 'Browsers'
    Phase = 'check'; Locks = 'msi', 'network:shared'
    Parallel = $true
    Run   = {
        Enable-Tls12
        $browsers = @(Get-InstalledBrowsers)
        if (-not $browsers.Count) { Set-StepNote 'none of Chrome, Edge or Firefox installed'; return }
        $notes = @()
        foreach ($b in $browsers) {
            $latest = Get-LatestBrowserVersion $b.Name $b.Version
            $have = ConvertTo-Version $b.Version
            $want = ConvertTo-Version $latest
            if (-not $have -or -not $want) {
                Write-Host "$($b.Name) $($b.Version): couldn't look up the current version."
                $notes += "$($b.Name) $($b.Version) (couldn't check)"
            } elseif ($have -ge $want) {
                Write-Host "$($b.Name) $($b.Version) is up to date."
                $notes += "$($b.Name) up to date"
            } elseif ($b.Path -and ($staged = Get-StagedBrowserVersion $b.Path) -and $staged -ge $want) {
                # Already downloaded, waiting for the browser to restart.
                Write-Host "$($b.Name) $staged is installed and is used once $($b.Name) restarts."
                $notes += "$($b.Name) $staged ready - restart it"
            } elseif ($Settings.UpdateBrowsers -and ($u = Get-BrowserUpdater $b.Name) -and
                      ($r = Update-Browser $b $u $want) -and $r.State -in 'updated', 'staged') {
                if ($r.State -eq 'updated') {
                    Write-Host "$($b.Name) updated: $($b.Version) -> $($r.Version)."
                    $notes += "$($b.Name) updated to $($r.Version)"
                } else {
                    Write-Host "$($b.Name) $($r.Version) is installed and is used once $($b.Name) restarts (it's open now)."
                    $notes += "$($b.Name) $($r.Version) ready - restart it"
                }
            } elseif ($have.Major -lt $want.Major) {
                Write-Warning "$($b.Name) $($b.Version) is behind (current: $latest). Open it, go to Help > About to let it update, then restart it."
                $notes += "$($b.Name) $($b.Version) behind $latest"
            } else {
                Write-Host "$($b.Name) $($b.Version): $latest is out - it updates itself; restarting the browser applies it."
                $notes += "$($b.Name) $latest available"
            }
        }
        Set-StepNote ($notes -join ', ')
    }
}
