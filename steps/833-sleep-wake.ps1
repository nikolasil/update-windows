# Sleep and wake: what woke the PC since the last run (and how often at night), the timers that
# will wake it, the devices allowed to, and what keeps it from sleeping right now. Warns about
# something other than this script's own scheduled run waking it at night 3 times or more.
# Changes nothing: turn a device's wake off in Device Manager (Power Management), wake timers in
# Power Options (Allow wake timers).
@{
    Name = 'Sleep and wake'
    Phase = 'check'
    When = { $Settings.CheckSleepWake }
    Run  = {
        $since = Get-StepLastDone 'sleep-wake'
        if (-not $since) { $since = (Get-Date).AddDays(-7) }
        $wakes = @(Get-WakeSummary @(Get-WakeEvents $since) 'Update Windows (update-windows)')
        $total = [int]($wakes | Measure-Object Count -Sum).Sum
        if ($wakes.Count) {
            Write-Host "Woke up $total time(s) since $($since.ToString('yyyy-MM-dd HH:mm')):"
            foreach ($w in $wakes) { Write-Host ("  {0,3} x {1}{2}{3}" -f $w.Count, $w.Source, $(if ($w.Night) { " ($($w.Night) at night)" }), $(if ($w.Own) { " - this script's scheduled run" })) }
        } else { Write-Host "Didn't wake from sleep since $($since.ToString('yyyy-MM-dd HH:mm'))." }
        foreach ($w in @($wakes | Where-Object { -not $_.Own -and $_.Night -ge 3 })) { Write-Warning "$($w.Source) woke the PC $($w.Night) times at night since the last run." }

        $timers = @(powercfg /waketimers 2>$null | Where-Object { $_ -match '\S' -and $_ -notmatch '^There are no active wake timers' })
        if (-not @($timers -match '\[').Count) { $timers = @() }   # "none" in another language: a timer names its [PROCESS] or [SERVICE]
        $armed = @(powercfg /devicequery wake_armed 2>$null | Where-Object { $_ -match '\S' -and $_ -ne 'NONE' })
        $requests = @(ConvertFrom-PowerRequests @(powercfg /requests 2>$null) | Where-Object { $_ -notmatch 'powershell\.exe' })
        $global:LASTEXITCODE = 0
        if ($timers.Count) { Write-Host 'Wake timers:'; $timers | ForEach-Object { Write-Host "  $_" } }
        if ($armed.Count) { Write-Host 'Devices that can wake it:'; $armed | ForEach-Object { Write-Host "  $_" } }
        if ($requests.Count) { Write-Host 'Keeping it from sleeping now:'; $requests | ForEach-Object { Write-Host "  $_" } }
        Save-StepDone 'sleep-wake'
        Set-StepNote ("$total wake-up(s)" + $(if (($n = ($wakes | Where-Object { -not $_.Own } | Measure-Object Night -Sum).Sum)) { ", $n at night" }) +
                      ", $($armed.Count) device(s) can wake it$(if ($requests.Count) { ", $($requests.Count) keeping it awake" })")
    }
}
