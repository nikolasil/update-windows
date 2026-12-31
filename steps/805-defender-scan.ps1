# Every DefenderScanEveryDays days, a Microsoft Defender quick scan (a few minutes), with what it
# found. Defender removes or quarantines threats by itself; this says so in the report. Skipped
# when another antivirus is in charge.
@{
    Name    = 'Defender scan'
    Phase = 'check'; Locks = 'disk'
    Heavy   = $true   # waits for a run on the charger (LightRunOnBattery)
    Timeout = 60
    When    = { $Settings.DefenderScanEveryDays -gt 0 }
    Run     = {
        $last = Get-StepLastDone 'defender-scan'
        if ($last -and $last.AddDays($Settings.DefenderScanEveryDays) -gt (Get-Date)) {
            Set-StepNote "not due until $($last.AddDays($Settings.DefenderScanEveryDays).ToString('yyyy-MM-dd'))"
            return
        }
        $status = try { Get-MpComputerStatus -ErrorAction Stop } catch { $why = $_; $null }
        if (-not $status) {
            $other = Get-OtherAntivirus   # some switch Defender off altogether
            if (-not $other) { throw $why }
            Set-StepNote "another antivirus is in charge ($other) - skipped"
            return
        }
        if (-not $status.AntivirusEnabled -or "$($status.AMRunningMode)" -notin 'Normal', 'EDR Block Mode') {
            Set-StepNote "Defender isn't the antivirus in charge ($($status.AMRunningMode)) - skipped"
            return
        }
        $start = Get-Date
        Write-Host 'Running a Defender quick scan...'
        Start-MpScan -ScanType QuickScan -ErrorAction Stop
        $found = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $_.InitialDetectionTime -ge $start.AddMinutes(-1) })
        Save-StepDone 'defender-scan'
        $took = [math]::Round(((Get-Date) - $start).TotalMinutes, 1)
        if (-not $found.Count) { Set-StepNote "quick scan found nothing ($took min)"; return }
        $names = @{}
        foreach ($t in @(Get-MpThreat -ErrorAction SilentlyContinue)) { $names["$($t.ThreatID)"] = $t.ThreatName }
        foreach ($f in $found) {
            $what = if ($names["$($f.ThreatID)"]) { $names["$($f.ThreatID)"] } else { "threat $($f.ThreatID)" }
            Write-Warning "Defender found $what in $(@($f.Resources) -join ', ') - $(if ($f.ActionSuccess) { 'dealt with' } else { 'NOT dealt with: open Windows Security > Virus & threat protection' })."
        }
        Set-StepNote "quick scan found $($found.Count) threat(s)"
    }
}
