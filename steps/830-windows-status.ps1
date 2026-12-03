# Reports things about Windows itself that updates can't fix. Changes nothing.
# - How long since the last restart (warns after MaxDaysWithoutRestart days; some updates only finish on restart).
# - Blue screens and unexpected shutdowns since the last run (warns), and which apps crashed (note only).
# - Whether Windows is activated, and when this Windows version stops getting security updates.
@{
    Name = 'Windows status'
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
        if (-not $since) { $since = (Get-Date).AddDays(-30) }
        $sinceText = $since.ToString('yyyy-MM-dd HH:mm')
        $bsod = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -ErrorAction SilentlyContinue)
        $lost = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -ErrorAction SilentlyContinue)
        $apps = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error'; Id = 1000; StartTime = $since } -ErrorAction SilentlyContinue)
        if ($bsod.Count) { Write-Warning "$($bsod.Count) blue screen(s) since $sinceText - see Reliability Monitor (perfmon /rel)." }
        if ($lost.Count) { Write-Warning "$($lost.Count) unexpected shutdown(s) since $sinceText (power loss, a freeze or a crash)." }
        if ($apps.Count) {
            Write-Host "App crashes since ${sinceText}:"
            $apps | Group-Object { $_.Properties[0].Value } | Sort-Object Count -Descending | Select-Object -First 5 |
                ForEach-Object { Write-Host ("  {0,3} x {1}" -f $_.Count, $_.Name) }
        }
        $notes += "$($bsod.Count) blue screens, $($apps.Count) app crashes since last run"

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

        Save-StepDone 'windows-status'
        Set-StepNote ($notes -join ', ')
    }
}
