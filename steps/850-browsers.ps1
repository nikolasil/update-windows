# Checks that Chrome, Edge and Firefox are on the current version. They update themselves, but an
# update only applies after the browser restarts, and sometimes one gets stuck. Changes nothing:
# a browser a whole version behind is a warning; a newer patch of the same version is a note.
@{
    Name  = 'Browsers'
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
