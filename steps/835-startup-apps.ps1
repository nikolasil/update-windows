# Lists what starts with Windows (Run keys, Startup folders, scheduled tasks at sign-in or boot) and
# warns about anything new or changed since the last run - often an app that added itself, but
# also how unwanted software keeps itself running. Changes nothing: switch items off in Task
# Manager > Startup apps, or in the app's own settings.
@{
    Name = 'Startup apps'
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
            $diff = Compare-StartupApps $old $apps
            foreach ($a in $diff.Added) { Write-Warning "New at startup: $($a.Name) ($($a.Where)): $($a.Command)" }
            foreach ($a in $diff.Changed) { Write-Warning "Changed at startup: $($a.Name) ($($a.Where)) now runs: $($a.Command)" }
            if ($diff.Added.Count) { $note += ", $($diff.Added.Count) new: $(($diff.Added | ForEach-Object Name) -join ', ')" }
            if ($diff.Changed.Count) { $note += ", $($diff.Changed.Count) changed" }
        } else {
            # (Not "warning": a line with that word marks the step as having warnings.)
            Write-Host 'First check: from now on, anything new or changed is pointed out.'
        }
        Save-StepState 'startup-apps' @($apps | ForEach-Object { [pscustomobject]$_ })
        Set-StepNote $note
    }
}
