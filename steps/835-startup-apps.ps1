# Lists what starts with Windows (Run keys, Startup folders, scheduled tasks at sign-in or boot) and
# points out anything new or changed since the last run, with who signed its program - often an app
# that added itself, but also how unwanted software keeps itself running. Only what isn't validly
# signed is a warning; an app that updated itself (only the version in its path changed) isn't
# pointed out. Changes nothing: switch items off in Task Manager > Startup apps, or in the app's own
# settings.
@{
    Name = 'Startup apps'
    Phase = 'check'
    Parallel = $true
    Run  = {
        $apps = @(Get-StartupApps | Sort-Object { -not $_.Enabled }, { $_.Where }, { $_.Name })
        $on = @($apps | Where-Object Enabled)
        Write-Host "$($on.Count) start with Windows ($($apps.Count - $on.Count) switched off):"
        foreach ($a in $on) {
            $name = if ($a.Name.Length -gt 30) { $a.Name.Substring(0, 27) + '...' } else { $a.Name }
            Write-Host ("  {0,-30} {1,-26} {2}" -f $name, $a.Where, $a.Command)
        }

        $old = Get-StepState 'startup-apps'
        $note = "$($on.Count) start with Windows"
        if ($null -ne $old) {
            # Something new or changed is a warning unless its program is validly signed; one whose
            # path only changed version (an app that updated itself) isn't pointed out at all.
            $show = { param($a) $a.Name -replace '-S-1-5-[\d-]+$', '' }   # a per-user task's name ends in your SID
            $was = @{}; foreach ($o in @($old)) { if ($o) { $was[$o.Key] = "$($o.Command)" } }
            $added = @(); $changed = @()
            $diff = Compare-StartupApps $old $apps
            foreach ($a in @($diff.Added)) {
                if (Test-OwnCommand $a.Command) { Write-Host "New at startup: this app's own ($(& $show $a), $($a.Where))"; continue }
                $sig = Get-CommandSigner $a.Command
                $line = "New at startup: $(& $show $a) ($($a.Where)): $($a.Command) - $(Format-CommandSigner $sig)"
                if ($sig.Status -eq 'Valid') { Write-Host $line } else { Write-Warning $line }
                $added += "$(& $show $a)$(if ($sig.Status -eq 'Valid') { " ($($sig.Signer))" })"
            }
            foreach ($a in @($diff.Changed)) {
                if (Test-OwnCommand $a.Command) { Write-Host "Changed at startup: this app's own ($(& $show $a), $($a.Where))"; continue }
                $sig = Get-CommandSigner $a.Command
                if ($sig.Status -eq 'Valid' -and (Test-VersionOnlyChange $was[$a.Key] $a.Command)) {
                    Write-Host "Updated itself: $(& $show $a) now runs $($a.Command) - $(Format-CommandSigner $sig)"
                    continue
                }
                $line = "Changed at startup: $(& $show $a) ($($a.Where)) now runs: $($a.Command) (was: $($was[$a.Key])) - $(Format-CommandSigner $sig)"
                if ($sig.Status -eq 'Valid') { Write-Host $line } else { Write-Warning $line }
                $changed += & $show $a
            }
            if ($added.Count) { $note += ", $($added.Count) new: $($added -join ', ')" }
            if ($changed.Count) { $note += ", changed: $($changed -join ', ')" }
        } else {
            # (Not "warning": a line with that word marks the step as having warnings.)
            Write-Host 'First check: from now on, anything new or changed is pointed out.'
        }
        Save-StepState 'startup-apps' @($apps | ForEach-Object { [pscustomobject]$_ })
        Set-StepNote $note
    }
}
