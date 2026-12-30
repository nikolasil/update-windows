# Updates every app winget knows about, one at a time, so one that fails doesn't hold up the rest
# and each app's result is in the log and the report. Store apps are left to the Store step.
# - Packages in WingetExclude (and winget ids in KeepPackages) are pinned for the run, so left alone.
# - An installer that fails only because another installation was running (1618) is retried up to 3
#   times, a minute apart.
# - Some installers report an error although they did update (Logi Options+ exits with 1008): one
#   that failed but is at the new version afterwards counts as updated.
# - With CheckInstallerSigners, each installer's signer is compared with the one seen last time; an
#   update whose installer is signed by someone else (or not validly signed any more) is skipped
#   this run, with a warning.
# - Two failures that nothing here can fix are warnings, not a failed step: a download that doesn't
#   match winget's checksum (winget won't run it), and an app installed for your user only (winget
#   won't update it as administrator).
# - An app that fails WingetFailStreak runs in a row gets a warning with what to do about it.
@{
    Name     = 'winget apps'
    Requires = 'winget'
    Run      = {
        $wingetArgs = Get-WingetArgs
        $leaveAlone = 'add it in Settings, What gets updated, "winget apps to leave alone"'
        $pinned = @(Add-WingetExclusions)
        $results = New-Object 'System.Collections.Generic.List[object]'
        try {
            $listed = @(winget upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null)
            $problem = Get-WingetListProblem $listed $LASTEXITCODE
            if ($problem) {
                $listed | ForEach-Object { Write-Host $_ }
                Write-Warning "No app was updated: $problem. If this goes on, open the Microsoft Store and update App Installer: winget is part of it."
                Set-StepNote $problem
                $global:LASTEXITCODE = 1
                return
            }
            $global:LASTEXITCODE = 0
            $leaveOut = @(@($Settings.WingetExclude) + @(Get-KeptPackages) | Where-Object { $_ })
            $apps = @(ConvertFrom-WingetTable $listed | Where-Object { $_.Id -and $_.Source -ne 'msstore' -and $leaveOut -notcontains $_.Id })
            if (-not $apps.Count) { Write-Host 'Nothing to update.' }
            else { Write-Host "$($apps.Count) app(s) to update: $(($apps | ForEach-Object { $_.Name }) -join ', ')" }

            $signers = @{}
            if ($Settings.CheckInstallerSigners) {
                $saved = Get-StepState 'installer-signers'
                if ($saved) { foreach ($p in $saved.PSObject.Properties) { $signers[$p.Name] = "$($p.Value)" } }
            }
            $i = 0
            foreach ($app in $apps) {
                $i++
                Write-Host ''
                Write-Host "($i/$($apps.Count)) $($app.Name) [$($app.Id)] $($app.Version) -> $($app.Available)"
                $result = [pscustomobject]@{ Id = $app.Id; Name = $app.Name; From = $app.Version; To = $app.Available; Result = ''; Ok = $false; Problem = '' }

                # Who signed the new installer, against last time.
                if ($Settings.CheckInstallerSigners) {
                    $sig = Get-InstallerSigner $app.Id
                    $change = Test-SignerChange $signers[$app.Id] $sig
                    if ($change) {
                        # Without a signer there is nothing to remember, so it's skipped every time.
                        Write-Warning ("$($app.Name): $change - not updated this run. " + $(if ($sig.Signer) { "If you don't trust it, $leaveAlone ($($app.Id)); otherwise the next run updates it." }
                                       else { "Runs keep skipping it while its installer isn't signed. If you trust it, update it from its own menu or website." }))
                        $result.Result = 'skipped: installer signer changed'
                        if ($sig.Signer) { $signers[$app.Id] = $sig.Signer }
                        $results.Add($result)
                        continue
                    }
                    if ($sig.Signer) { $signers[$app.Id] = $sig.Signer }
                }

                $ok = $false; $reported = $null
                for ($try = 1; $try -le 4 -and -not $ok; $try++) {
                    $out = @(winget upgrade --id $app.Id --exact --include-unknown @wingetArgs 2>&1 | ForEach-Object { "$_" })
                    $code = $LASTEXITCODE
                    $out | ForEach-Object { Write-Host $_ }
                    $installerCode = if (($out -join "`n") -match 'Installer failed with exit code: (-?\d+)') { $Matches[1] }
                    if ($code -eq 0) { $ok = $true; break }
                    # Another installation is running: wait a minute and try again (3 times).
                    if ($installerCode -eq '1618' -and $try -le 3) {
                        Write-Host "Another installation was in progress - retrying $($app.Id) in 60 s (attempt $try of 3)..."
                        Start-Sleep -Seconds 60
                        continue
                    }
                    break
                }
                if (-not $ok -and $app.Available -and (Test-WingetVersionInstalled $app.Id $app.Available)) {
                    Write-Host "$($app.Id)'s installer reported an error, but $($app.Available) is installed - counted as updated."
                    $ok = $true; $reported = $installerCode
                }
                $result.Ok = $ok
                # winget's own codes: 0x8A150011 (the download doesn't match the checksum) and 0x8A15007D
                # (installed for this user only, and winget is running as administrator).
                if (-not $ok -and -not $installerCode) {
                    if ($code -eq -1978335215) { $result.Problem = 'checksum' }
                    elseif ($code -eq -1978335107) { $result.Problem = 'user only' }
                }
                $result.Result = if ($ok -and $reported) { "updated (the installer reported error $reported)" }
                                 elseif ($ok) { 'updated' }
                                 elseif ($result.Problem -eq 'checksum') { "not updated: the download doesn't match winget's checksum" }
                                 elseif ($result.Problem -eq 'user only') { "not updated: installed for your user only" }
                                 elseif ($installerCode) { "failed (installer exit code $installerCode)" }
                                 else { "failed (winget exit code $code)" }
                $results.Add($result)
            }
            if ($Settings.CheckInstallerSigners -and $signers.Count) { Save-StepState 'installer-signers' $signers }
        } finally { Remove-WingetExclusions $pinned }

        # Each app's result, for the log and the report.
        $all = $results.ToArray()
        if ($all.Count) {
            Write-Host ''
            Write-Host 'Results:'
            foreach ($r in $all) { Write-Host "  $($r.Name) $($r.From) -> $($r.To): $($r.Result)" }
        }

        # Apps that keep failing.
        $notUpdated = @($all | Where-Object { -not $_.Ok -and ($_.Problem -or $_.Result -like 'failed*') })
        $streaks = Update-FailStreaks (Get-StepState 'winget-failures') @($notUpdated | ForEach-Object Id) @($all | Where-Object Ok | ForEach-Object Id)
        Save-StepState 'winget-failures' $streaks
        foreach ($r in $notUpdated) {
            $n = [int]$streaks[$r.Id]
            $often = $Settings.WingetFailStreak -gt 0 -and $n -ge $Settings.WingetFailStreak
            if ($r.Problem -eq 'checksum') {
                Write-Warning ("$($r.Name) wasn't updated: the downloaded installer doesn't match winget's checksum, so winget won't run it. Nothing is wrong on your PC; it's tried again next run." +
                               $(if ($often) { " It has been like this $n runs in a row. To stop trying, $leaveAlone ($($r.Id))." }))
            } elseif ($r.Problem -eq 'user only') {
                Write-Warning ("$($r.Name) wasn't updated: it's installed only for you, not for everyone on this PC, and runs can't update those. Open $($r.Name) and update it from its own menu. " +
                               "To stop trying, $leaveAlone ($($r.Id)).")
            } elseif ($often) {
                Write-Warning ("$($r.Name) has failed to update $n runs in a row. Uninstalling it and installing it again often helps. " +
                               "To stop trying, $leaveAlone ($($r.Id)).")
            }
        }

        $updated = @($all | Where-Object Ok)
        $failed = @($all | Where-Object { -not $_.Ok -and $_.Result -like 'failed*' })
        $skipped = @($all | Where-Object { $_.Result -like 'skipped*' })
        $note = if (-not $all.Count) { 'nothing to update' } else { "$($updated.Count) updated" }
        $odd = @($updated | Where-Object { $_.Result -like '*reported*' })
        if ($odd.Count) { $note += " ($(($odd | ForEach-Object Id) -join ', '): the installer reported an error, but it's at the new version)" }
        if ($skipped.Count) { $note += ", skipped (signer changed): $(($skipped | ForEach-Object Id) -join ', ')" }
        if ($failed.Count) { $note += ", failed: $(($failed | ForEach-Object Id) -join ', ')" }
        $blocked = @($all | Where-Object Problem)
        if ($blocked.Count) { $note += ", not updated (see the warnings): $(($blocked | ForEach-Object Id) -join ', ')" }
        Set-StepNote $note
        $global:LASTEXITCODE = if ($failed.Count) { 1 } else { 0 }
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
