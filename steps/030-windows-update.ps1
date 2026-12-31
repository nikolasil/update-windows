# Installs what Windows Update installs by itself (including drivers, unless WindowsUpdateSkipDrivers),
# except the KBs in WindowsUpdateSkipKBs. Optional and preview updates are left to you: the step
# 'Optional updates' lists them. Never restarts by itself.
# It may start before the restore point is ready: it only looks then, and waits (Wait-StepGate) before it installs.
@{
    Name    = 'Windows Update'
    Phase = 'update'; Anytime = $true; Locks = 'wua'   # searches at once; Wait-StepGate before it installs
    Timeout = 180
    Run     = {
        $filter = Get-WindowsUpdateFilter
        Write-Host 'Leaving out optional and preview updates: Settings > Windows Update > Advanced options > Optional updates has them.'
        if ($filter.UpdateType) { Write-Host 'Leaving out driver updates (WindowsUpdateSkipDrivers).' }
        if ($filter.NotKBArticleID) { Write-Host "Leaving out KB$($filter.NotKBArticleID -join ', KB') (WindowsUpdateSkipKBs)." }

        Clear-WaitingUpdates
        $found = Find-WindowsUpdates
        foreach ($u in @($found.Updates | Where-Object { $_.Restart })) { Write-Host "Installed already, waiting for a restart: $($u.Title)" }
        $install = @(Select-UpdatesToInstall $found.Updates $filter)
        if (-not $install.Count) {
            Save-WaitingUpdates $found @($found.Updates | Where-Object { -not $_.Restart })
            Write-Host 'No Windows updates available.'; Set-StepNote 'nothing to install'; return
        }

        if ((Get-Command Wait-StepGate -ErrorAction SilentlyContinue) -and -not (Wait-StepGate -Locks msi, servicing)) {
            Write-Host 'The run is being stopped: nothing was installed.'
            Set-StepNote "stopped before installing $($install.Count) update(s)"
            return
        }

        $restart = $false; $refused = 0; $n = 0; $busyMinutes = 10
        $final = @(foreach ($u in $install) {
            $n++
            Write-Host "[$n/$($install.Count)] $($u.Title) (up to $(Format-Size $u.Bytes))..."
            $r = Install-FoundUpdate $found.Session $u $busyMinutes
            if ($r.Result -eq 'NotStarted') { $busyMinutes = 0 }   # waited long enough: not again for each of the others
            if ($r.Restart) { $restart = $true }
            if ($r.Threw -and $r.Result -eq 'Failed') { $refused++ }
            if ($r.Result -eq 'NotNeeded') { Write-Host '  It came another way meanwhile.' }
            elseif ($r.Code) { Write-Host "  $($r.Result): $(Format-UpdateError $r.Code)" }
            [pscustomobject]@{ KB = $(if (@($u.KBs).Count) { "KB$(@($u.KBs)[0])" }); Size = Format-Size $u.Bytes; Result = $r.Result; Title = $u.Title; Code = $r.Code; Found = $u }
        })
        $final | Format-Table -AutoSize -Wrap KB, Size, Result, Title
        # Not one could even be started: the step failed (and is tried again when it was the network).
        if ($refused -eq $final.Count) { throw "Windows Update couldn't install anything: $(Format-UpdateError $final[-1].Code)" }

        $bad = @($final | Where-Object { $_.Result -eq 'Failed' })
        # Stopped, refused, or not begun: not installed either.
        $not = @($final | Where-Object { $_.Result -notin 'Failed', 'Installed', 'InstalledWithErrors', 'NotNeeded' })
        if ($bad.Count) { Write-Warning "Failed to install: $(($bad | ForEach-Object Title) -join '; ')" }
        if ($not.Count) { Write-Warning "Not installed yet: $(($not | ForEach-Object { "$($_.Title) ($($_.Result))" }) -join '; '). The next run tries again." }
        # Defender's virus definitions come almost every day: said apart, so that a real update stands out.
        $well = @($final | Where-Object { $bad -notcontains $_ -and $not -notcontains $_ })
        $virus = @($well | Where-Object { Test-VirusDefinitions $_.Found }).Count
        # A real update can change what else Windows offers: 'Optional updates' then looks for itself.
        if ($well.Count -eq $virus) {
            $gone = @($well | ForEach-Object { $_.Found })
            Save-WaitingUpdates $found @($found.Updates | Where-Object { -not $_.Restart -and $gone -notcontains $_ })
        }
        if ($restart) { Write-Host 'Windows needs a restart to finish installing.' }
        $parts = @(if ($well.Count - $virus -or -not $virus) { "$($well.Count - $virus) installed" }
                   if ($virus) { 'virus definitions updated' }
                   if ($bad.Count) { "$($bad.Count) failed" }
                   if ($not.Count) { "$($not.Count) not installed yet" })
        Set-StepNote ($parts -join ', ')
    }
    Check   = {
        Clear-WaitingUpdates
        $found = Find-WindowsUpdates
        Save-WaitingUpdates $found @($found.Updates | Where-Object { -not $_.Restart })
        $updates = @(Select-UpdatesToInstall $found.Updates (Get-WindowsUpdateFilter))
        $updates | Format-Table -AutoSize -Wrap @{ Name = 'KB'; Expression = { if (@($_.KBs).Count) { "KB$(@($_.KBs)[0])" } } }, @{ Name = 'Size'; Expression = { Format-Size $_.Bytes } }, Title
        Set-StepNote $(if ($updates.Count) { "$($updates.Count) available" } else { 'up to date' })
    }
}
