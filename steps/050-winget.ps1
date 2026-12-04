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
# - An app that fails WingetFailStreak runs in a row gets a warning with what to do about it.
@{
    Name     = 'winget apps'
    Requires = 'winget'
    Run      = {
        $wingetArgs = Get-WingetArgs
        $pinned = @(Add-WingetExclusions)
        $results = New-Object 'System.Collections.Generic.List[object]'
        try {
            $listed = @(winget upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>$null)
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
                $result = [pscustomobject]@{ Id = $app.Id; Name = $app.Name; From = $app.Version; To = $app.Available; Result = ''; Ok = $false }

                # Who signed the new installer, against last time.
                if ($Settings.CheckInstallerSigners) {
                    $sig = Get-InstallerSigner $app.Id
                    $change = Test-SignerChange $signers[$app.Id] $sig
                    if ($change) {
                        Write-Warning "$($app.Name): $change - not updated this run. If you don't trust it, add $($app.Id) to WingetExclude; otherwise the next run updates it."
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
                $result.Result = if ($ok -and $reported) { "updated (the installer reported error $reported)" }
                                 elseif ($ok) { 'updated' }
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
        $streaks = Update-FailStreaks (Get-StepState 'winget-failures') @($all | Where-Object { -not $_.Ok -and $_.Result -like 'failed*' } | ForEach-Object Id) @($all | Where-Object Ok | ForEach-Object Id)
        Save-StepState 'winget-failures' $streaks
        foreach ($r in @($all | Where-Object { -not $_.Ok -and $_.Result -like 'failed*' })) {
            $n = [int]$streaks[$r.Id]
            if ($Settings.WingetFailStreak -gt 0 -and $n -ge $Settings.WingetFailStreak) {
                Write-Warning ("$($r.Name) has failed to update $n runs in a row. Reinstalling it often helps: winget uninstall --id $($r.Id) --exact, then winget install --id $($r.Id) --exact. " +
                               "Or add $($r.Id) to WingetExclude to leave it alone.")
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
