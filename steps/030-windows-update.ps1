# Installs what Windows Update installs by itself (including drivers, unless WindowsUpdateSkipDrivers),
# except the KBs in WindowsUpdateSkipKBs. Optional and preview updates are left to you: the step
# 'Optional updates' lists them. Never restarts by itself.
@{
    Name    = 'Windows Update'
    Phase = 'update'; Anytime = $true; Locks = 'wua'   # searches at once; Wait-StepGate before it installs
    Timeout = 180
    Run     = {
        if (-not (Get-Module -ListAvailable PSWindowsUpdate)) {
            Write-Host 'Installing the PSWindowsUpdate module (one-time)...'
            Enable-Tls12
            if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
                Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
            }
            Install-Module PSWindowsUpdate -Scope AllUsers -Force -ErrorAction Stop
        }
        Import-Module PSWindowsUpdate -ErrorAction Stop

        $filter = Get-WindowsUpdateFilter
        Write-Host 'Leaving out optional and preview updates: Settings > Windows Update > Advanced options > Optional updates has them.'
        if ($filter.UpdateType) { Write-Host 'Leaving out driver updates (WindowsUpdateSkipDrivers).' }
        if ($filter.NotKBArticleID) { Write-Host "Leaving out KB$($filter.NotKBArticleID -join ', KB') (WindowsUpdateSkipKBs)." }

        $updates = @(Install-WindowsUpdate -AcceptAll -IgnoreReboot @filter -ErrorAction Stop)
        if (-not $updates.Count) { Write-Host 'No Windows updates available.'; Set-StepNote 'nothing to install'; return }

        # Keep the last status reported for each update.
        $final = @($updates | Group-Object Title | ForEach-Object { $_.Group[-1] })
        $final | Format-Table -AutoSize -Wrap KB, Size, Result, Title
        $bad = @($final | Where-Object { $_.Result -eq 'Failed' })
        # Stopped, refused, or only downloaded: not installed either.
        $not = @($final | Where-Object { $_.Result -and $_.Result -notin 'Failed', 'Installed', 'InstalledWithErrors' })
        if ($bad.Count) { Write-Warning "Failed to install: $(($bad | ForEach-Object Title) -join '; ')" }
        if ($not.Count) { Write-Warning "Not installed yet: $(($not | ForEach-Object { "$($_.Title) ($($_.Result))" }) -join '; '). The next run tries again." }
        # Defender's virus definitions come almost every day: said apart, so that a real update stands out.
        $well = @($final | Where-Object { $bad -notcontains $_ -and $not -notcontains $_ })
        $virus = @($well | Where-Object { "$($_.KB) $($_.Title)" -match 'KB2267602' }).Count
        $parts = @(if ($well.Count - $virus -or -not $virus) { "$($well.Count - $virus) installed" }
                   if ($virus) { 'virus definitions updated' }
                   if ($bad.Count) { "$($bad.Count) failed" }
                   if ($not.Count) { "$($not.Count) not installed yet" })
        Set-StepNote ($parts -join ', ')
    }
    Check   = {
        if (-not (Get-Module -ListAvailable PSWindowsUpdate)) { Set-StepNote 'PSWindowsUpdate not installed yet - a normal run installs it'; return }
        Import-Module PSWindowsUpdate -ErrorAction Stop
        $filter = Get-WindowsUpdateFilter
        $updates = @(Get-WindowsUpdate @filter -ErrorAction Stop)
        $updates | Format-Table -AutoSize -Wrap KB, Size, Title
        Set-StepNote $(if ($updates.Count) { "$($updates.Count) available" } else { 'up to date' })
    }
}
