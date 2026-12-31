# Lists the updates Windows Update has but didn't install: optional ones (drivers, previews, feature
# updates) that Windows only installs when you ask, and any left over after the Windows Update step
# (WindowsUpdateSkipDrivers and WindowsUpdateSkipKBs leave some out on purpose). Changes nothing.
# The Windows Update step's list, when it ran just before and nothing changed since: looking takes half a minute.
# To install them: Settings > Windows Update > Advanced options > Optional updates.
@{
    Name    = 'Optional updates'
    Phase = 'check'; Anytime = $true; After = 'Windows Update', '* drivers and BIOS'; Locks = 'wua', 'network:shared'
    Timeout = 15
    When    = { $Settings.ListOptionalUpdates }
    Run     = {
        $waiting = @(Get-WaitingUpdates $Results)
        if (-not $waiting.Count) { Set-StepNote 'none waiting'; return }
        Write-Host 'Waiting in Windows Update, not installed:'
        foreach ($u in $waiting | Sort-Object Kind, Title) {
            Write-Host ("  {0,-8} {1,9}  {2}{3}" -f $u.Kind, (Format-Size $u.Bytes), $u.Title, $(if ($u.Optional) { ' (optional)' }))
        }
        $drivers = @($waiting | Where-Object Kind -eq 'driver').Count
        Set-StepNote "$($waiting.Count) waiting ($drivers driver(s), $(@($waiting | Where-Object Optional).Count) optional)"
    }
    Check   = {
        $waiting = @(Get-WaitingUpdates $Results)
        $waiting | ForEach-Object { Write-Host "  $($_.Kind): $($_.Title)" }
        Set-StepNote $(if ($waiting.Count) { "$($waiting.Count) waiting" } else { 'none waiting' })
    }
}
