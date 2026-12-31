# Reports things about Windows itself that updates can't fix. Changes nothing.
# - How long since the last restart (warns after MaxDaysWithoutRestart days; some updates only finish on restart).
# - Blue screens and unexpected shutdowns since the last run (warns), and which apps crashed or hung (note only).
# - How long Windows took to start, and which apps or drivers slowed it down.
# Crash counts and the startup time are charted in History.html.
# - Whether Windows is activated, and when this Windows version stops getting security updates.
# - What is waiting for a restart, if anything.
# - Windows updates that keep failing (2 or more tries in 60 days and none worked since; warns), with
#   what usually fixes the error.
@{
    Name = 'Windows status'
    Phase = 'check'; After = 'System file check'   # its repairs can need a restart
    Run  = {
        $notes = @()
        $os = Get-CimInstance Win32_OperatingSystem

        $days = [math]::Floor(((Get-Date) - $os.LastBootUpTime).TotalDays)
        Write-Host "Last restart: $($os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm')) ($days days ago)."
        if ($Settings.MaxDaysWithoutRestart -gt 0 -and $days -ge $Settings.MaxDaysWithoutRestart) {
            $fastStartup = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled -eq 1
            Write-Warning "Windows hasn't restarted in $days days.$(if ($fastStartup) { ' Shutting down does not count with Fast Startup on - use Restart.' })"
        }
        $notes += "up $days days"

        # Crashes since the last run of this step (or the last 30 days the first time).
        $since = Get-StepLastDone 'windows-status'
        $firstTime = -not $since
        if ($firstTime) { $since = (Get-Date).AddDays(-30) }
        $sinceText = $since.ToString('yyyy-MM-dd HH:mm')
        $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -ErrorAction SilentlyContinue)
        $lost = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -ErrorAction SilentlyContinue)
        $apps = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue)
        $hangs = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Hang'; Id = 1002; StartTime = $since } -ErrorAction SilentlyContinue)
        if ($bsod.Count) { Write-Warning "$($bsod.Count) blue screen(s) since $sinceText - see Reliability Monitor (perfmon /rel)." }
        if ($lost.Count) { Write-Warning "$($lost.Count) unexpected shutdown(s) since $sinceText (power loss, a freeze or a crash)." }
        if ($apps.Count) {
            # Which app, in what part (module), with what error - and whether it was updated since.
            Write-Host "App crashes since ${sinceText}:"
            foreach ($c in @(Get-CrashSummary @(Get-CrashEvents $since)) | Select-Object -First 8) {
                $why = @($c.Module, $(if ($c.Hint) { "$($c.Code) $($c.Hint)" } else { $c.Code })) | Where-Object { $_ }
                Write-Host ("  {0,3} x {1} {2} ({3}){4}" -f $c.Count, $c.App, $c.Version, ($why -join ', '),
                    $(if ($c.Fixed) { " - updated to $($c.Now) since, which may have fixed it" } elseif ($c.Count -ge 3 -and ($fix = Get-CrashFixHint $c.App)) { " - $fix" }))
            }
        }
        if ($hangs.Count) {
            Write-Host "Apps that stopped responding since ${sinceText}:"
            $hangs | Group-Object { $_.Properties[0].Value } | Sort-Object Count -Descending | Select-Object -First 5 |
                ForEach-Object { Write-Host ("  {0,3} x {1}" -f $_.Count, $_.Name) }
        }
        $notes += "$($bsod.Count) blue screens, $($apps.Count) app crashes since last run"
        # Counts since the last run; the first time they cover 30 days, which would spike the chart.
        if (-not $firstTime) {
            Set-StepTrend 'Blue screens' '' $bsod.Count
            Set-StepTrend 'Unexpected shutdowns' '' $lost.Count
            Set-StepTrend 'App crashes' '' $apps.Count
            Set-StepTrend 'App hangs' '' $hangs.Count
        }

        # Startup time: Windows measures each full start (not waking from sleep) in event 100, and
        # names what slowed it in events 101-110 (apps, drivers, services...).
        $perf = 'Microsoft-Windows-Diagnostics-Performance/Operational'
        $boots = @(Get-WinEvent -FilterHashtable @{ LogName = $perf; Id = 100; StartTime = $since } -ErrorAction SilentlyContinue)
        if ($boots.Count) {
            $data = @(([xml]$boots[0].ToXml()).Event.EventData.Data)   # the newest start
            $ms = ($data | Where-Object Name -eq 'BootTime').'#text'
            if ($ms -as [double]) {
                $secs = [math]::Round([double]$ms / 1000)
                Write-Host "Last startup took $secs s ($($boots[0].TimeCreated.ToString('yyyy-MM-dd HH:mm')))."
                Set-StepTrend 'Startup seconds' '' $secs
                $notes += "started in $secs s"
            }
            $slow = @(Get-WinEvent -FilterHashtable @{ LogName = $perf; Id = 101..110; StartTime = $since } -ErrorAction SilentlyContinue | ForEach-Object {
                $d = @(([xml]$_.ToXml()).Event.EventData.Data)
                $who = ($d | Where-Object { $_.Name -in 'FriendlyName', 'Name' } | Select-Object -First 1).'#text'
                $took = ($d | Where-Object Name -eq 'TotalTime').'#text'
                if ($who) { [pscustomobject]@{ Name = $who; Ms = [double]$took } }
            })
            if ($slow.Count) {
                Write-Host 'Slowed down startup:'
                $slow | Group-Object Name | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Ms = ($_.Group | Measure-Object Ms -Maximum).Maximum } } |
                    Sort-Object Ms -Descending | Select-Object -First 5 |
                    ForEach-Object { Write-Host ("  {0,5:N1} s  {1}" -f ($_.Ms / 1000), $_.Name) }
            }
        }

        # Activation: the Windows licence (this application ID) with a product key installed.
        $lic = @(Get-CimInstance SoftwareLicensingProduct -Filter "ApplicationID = '55c92734-d682-4d71-983e-d6ec3f16059f' AND PartialProductKey IS NOT NULL" -ErrorAction SilentlyContinue)
        if ($lic | Where-Object LicenseStatus -eq 1) { $notes += 'activated' }
        elseif ($lic.Count) { Write-Warning 'Windows is not activated.'; $notes += 'NOT activated' }

        # Support end. ProductName says "Windows 10" on Windows 11 too, so go by the build number.
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $build = [int]$cv.CurrentBuild
        $name = "Windows $(if ($build -ge 22000) { '11' } else { '10' }) $($cv.DisplayVersion)"
        if (Test-Path 'HKLM:\SOFTWARE\Microsoft\WindowsSelfHost\Applicability\BranchName') {
            $notes += "$name (Insider build)"
        } else {
            $end = Get-WindowsSupportEnd $build $cv.DisplayVersion $cv.EditionID
            if (-not $end) { $notes += "$name (support end unknown)" }
            else {
                $left = [math]::Floor(($end - (Get-Date)).TotalDays)
                Write-Host "$name ($($cv.EditionID)) gets security updates until $($end.ToString('yyyy-MM-dd'))."
                if ($left -lt 0) { Write-Warning "$name stopped getting security updates on $($end.ToString('yyyy-MM-dd')). Install the newer version from Windows Update (Settings > Windows Update)." }
                elseif ($left -le 60) { Write-Warning "$name stops getting security updates on $($end.ToString('yyyy-MM-dd')) ($left days). Move to the newer version soon." }
                $notes += "$name supported until $($end.ToString('yyyy-MM-dd'))"
            }
        }

        # What is waiting for a restart.
        $waiting = @(Get-RestartPendingReasons)
        if ($waiting.Count) {
            Write-Host 'Waiting for a restart:'
            $waiting | ForEach-Object { Write-Host "  - $_" }
            if (Test-RestartPending) { $notes += 'restart pending' }
        }

        # Updates that keep failing.
        try {
            # (Those you leave out don't count.)
            $left = @($Settings.WindowsUpdateSkipKBs | ForEach-Object { [regex]::Matches("$_", '\d{6,8}') } | ForEach-Object { "KB$($_.Value)" })
            $failing = @(Select-FailingUpdates (Get-WindowsUpdateHistory) | Where-Object { -not $_.KB -or $left -notcontains $_.KB })
            foreach ($f in $failing) {
                $hint = Get-UpdateErrorHint $f.Code
                Write-Warning ("Windows Update failed to install $($f.Title) $($f.Fails) times (last on $($f.LastTry.ToString('yyyy-MM-dd')), error $($f.Code))." +
                               $(if ($hint) { " $hint" }) +
                               $(if ($f.KB) { " It can be downloaded from https://www.catalog.update.microsoft.com/Search.aspx?q=$($f.KB), or left out with WindowsUpdateSkipKBs." }))
            }
            if ($failing.Count) { $notes += "$($failing.Count) update(s) keep failing" }
        } catch { Write-Host "Couldn't read Windows Update's history: $_" }

        Save-StepDone 'windows-status'
        Set-StepNote ($notes -join ', ')
    }
}
