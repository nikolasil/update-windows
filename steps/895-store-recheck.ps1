# The Store apps the "Microsoft Store apps" step left waiting for the Store (winget can't update
# them here): near the end of the run, asks the Store to look again and says which caught up. One
# that has waited StoreWaitWarnDays or more gets a warning: the Store's own scan isn't getting to it.
# When that step ran just before and everything has waited for days already, its list is the answer.
@{
    Name     = 'Store apps, second look'
    Phase = 'check'; Locks = 'winget', 'network:shared'
    Requires = 'winget'
    Timeout  = 5
    Run      = {
        $waiting = @(Get-StepState 'store-waiting' | ForEach-Object { $_ } | Where-Object { $_ })   # (a saved list comes back as one item)
        if (-not $waiting.Count) { Set-StepNote 'nothing waiting for the Store'; return }
        Write-Host "Waiting for the Store since earlier: $(($waiting | ForEach-Object { $_.Name }) -join ', ')"
        # Give the Store up to two minutes since that step asked it, for apps waiting since today. One that has waited for
        # days doesn't move in two minutes: a look is enough, and that step had one.
        $today = (Get-Date).ToString('yyyy-MM-dd')
        $ids = @($waiting | ForEach-Object { "$($_.Id)" })
        $age = if ($Results -and $Results.'Microsoft Store apps') {
            ([datetime]::UtcNow - (Get-Item -LiteralPath (Join-Path $LogRoot 'state\store-waiting.json')).LastWriteTimeUtc).TotalSeconds
        }
        $justSeen = $null -ne $age -and $age -ge 0 -and $age -lt 3600
        if ($justSeen -and -not @($waiting | Where-Object { $_.Since -eq $today }).Count) {
            Write-Host 'The Store apps step looked a moment ago.'
            $behind = $waiting
        } else {
            try {
                $r = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
                    Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop
                if ($r.ReturnValue -eq 0) { Write-Host 'Asked the Store to look for updates again.' }
            } catch { Write-Host "Couldn't ask the Store to look again ($_)." }

            $waits = [math]::Ceiling([math]::Max(0, 120 - $(if ($justSeen) { $age } else { 0 })) / 15)
            $clock = [Diagnostics.Stopwatch]::StartNew()   # winget itself can be slow, and this step has five minutes
            for ($i = 0; $i -le $waits; $i++) {
                if ($i) { Start-Sleep -Seconds 15 }
                $listed = @(Get-WingetUpgrades '--source', 'msstore')
                $problem = Get-WingetListProblem $listed $LASTEXITCODE
                if ($problem) {   # not the same as nothing waiting
                    $global:LASTEXITCODE = 0
                    Write-Host "Couldn't see which still wait: $problem. The next run looks again."
                    Set-StepNote "couldn't look: $problem"
                    return
                }
                $behind = @(ConvertFrom-WingetTable $listed |
                    Where-Object { $ids -contains "$($_.Id)" })
                $global:LASTEXITCODE = 0
                if (-not @(Merge-StoreWaiting $waiting $behind | Where-Object { $_.Since -eq $today }).Count -or $clock.Elapsed.TotalSeconds -ge 120) { break }
            }
        }

        $still = @(Merge-StoreWaiting $waiting $behind)
        $caught = @($waiting | Where-Object { @($behind | ForEach-Object { "$($_.Id)" }) -notcontains "$($_.Id)" })
        foreach ($c in $caught) { Write-Host "$($c.Name): no longer waiting for $($c.Available)." }
        $warnDays = $Settings.StoreWaitWarnDays
        foreach ($s in $still) {
            $days = ((Get-Date).Date - [datetime]$s.Since).Days
            $line = "$($s.Name) $($s.Version) -> $($s.Available): still waiting for the Store$(if ($days) { " ($days day(s))" })"
            if ($warnDays -gt 0 -and $days -ge $warnDays) {
                Write-Warning "$line - the Store's own scan isn't getting to it. Open the Store's Downloads (ms-windows-store://downloadsandupdates) and press Get updates."
            } else { Write-Host $line }
        }
        Save-StepState 'store-waiting' $still
        $parts = @()
        if ($caught.Count) { $parts += "no longer waiting: $(($caught | ForEach-Object { $_.Name }) -join ', ')" }
        if ($still.Count) { $parts += "still waiting: $(($still | ForEach-Object { "$($_.Name) (since $($_.Since))" }) -join ', ')" }
        Set-StepNote ($parts -join '; ')
    }
}
