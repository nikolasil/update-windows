# Reports how the drives and (on laptops) the battery are doing. Changes nothing.
# Drives: Windows' health status plus SMART counters - wear, temperature, uncorrected read errors.
# Wear, temperature and battery capacity are charted in History.html (a drive wearing 5% in a
# month gets a warning).
# Battery: how much of its original capacity is left; the full Windows battery report is saved in
# update-logs\Battery report\.
@{
    Name = 'Disk and battery health'
    Parallel = $true
    Run  = {
        $notes = @()

        foreach ($disk in @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Sort-Object DeviceId)) {
            $name = "$($disk.FriendlyName)".Trim()
            $c = $disk | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            $facts = @("$($disk.HealthStatus)".ToLower())
            if ($c.Wear -gt 0) { $facts += "$($c.Wear)% worn" }
            if ($c.Temperature -gt 0) { $facts += "$($c.Temperature) C" }
            Write-Host ("  {0,-40} {1}" -f $name, ($facts -join ', '))
            if ($null -ne $c.Wear) { Set-StepTrend 'Drive wear %' $name $c.Wear }
            if ($c.Temperature -gt 0) { Set-StepTrend 'Drive temperature C' $name $c.Temperature }

            if ("$($disk.HealthStatus)" -ne 'Healthy') { Write-Warning "$name reports its health as $($disk.HealthStatus) - back up its data." }
            if ($c.Wear -ge 80) { Write-Warning "$name is $($c.Wear)% worn out - plan to replace it." }
            if ($c.ReadErrorsUncorrected -gt 0) { Write-Warning "$name has $($c.ReadErrorsUncorrected) uncorrected read errors - back up its data." }
            if ($c.Temperature -ge 70) { Write-Warning "$name is running hot ($($c.Temperature) C)." }
            if ("$($disk.HealthStatus)" -ne 'Healthy' -or $c.Wear -ge 80 -or $c.ReadErrorsUncorrected -gt 0) { $notes += "$name needs attention" }
        }
        $diskCount = @(Get-PhysicalDisk -ErrorAction SilentlyContinue).Count
        if (-not $notes.Count) { $notes += "$diskCount drive(s) healthy" }

        # Capacity is in mWh: what a full charge holds now vs. when the battery was new.
        $design = @(Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryStaticData -ErrorAction SilentlyContinue)[0].DesignedCapacity
        $full   = @(Get-CimInstance -Namespace 'root\wmi' -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue)[0].FullChargedCapacity
        if ($design -and $full) {
            $pct = [math]::Round(100 * $full / $design)
            Write-Host "  Battery holds $pct% of its original capacity."
            if ($pct -lt 60) { Write-Warning "The battery holds only $pct% of its original capacity." }
            $notes += "battery at $pct% of original capacity"
            Set-StepTrend 'Battery capacity %' 'Battery' $pct

            $dir = Join-Path $LogRoot "Battery report\$(Get-Date -Format 'yyyy-MM')"
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            powercfg /batteryreport /output (Join-Path $dir "$(Get-Date -Format 'yyyy-MM-dd').html") | Out-Null
            $global:LASTEXITCODE = 0
        }

        Set-StepNote ($notes -join ', ')
    }
}
