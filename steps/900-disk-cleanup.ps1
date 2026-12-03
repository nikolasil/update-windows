# Frees disk space: old temp files, package manager caches, superseded Windows components.
@{
    Name    = 'Disk cleanup'
    Timeout = 90
    Run     = {
        $driveName = $env:SystemDrive.TrimEnd(':')
        $freeBefore = (Get-PSDrive $driveName).Free

        # Only temp files older than a few days; newer ones may belong to running programs.
        $days = $Settings.TempFileAgeDays
        $cutoff = (Get-Date).AddDays(-$days)
        foreach ($dir in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))) {
            Get-ChildItem -LiteralPath $dir -Recurse -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cutoff } |
                Remove-Item -Force -ErrorAction SilentlyContinue
        }
        Write-Host "Removed temp files older than $days days."

        if (Test-Tool choco) { choco cache remove }
        if (Test-Tool npm)   { npm cache verify }

        # Windows refuses component cleanup while a restart is pending.
        if (Test-RestartPending) {
            Write-Host 'Skipped Windows component cleanup - a restart is pending. It will run next time.'
        } else {
            Write-Host 'Cleaning up superseded Windows components (can take several minutes)...'
            Dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet
        }

        $freedGB = [math]::Max(0, [math]::Round(((Get-PSDrive $driveName).Free - $freeBefore) / 1GB, 2))
        Write-Host "Freed about $freedGB GB on ${driveName}:."
        Set-StepNote "freed about $freedGB GB"
    }
}
