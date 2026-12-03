# Frees disk space: old temp files, the Windows Update and Delivery Optimization download caches,
# old crash dumps and error reports, Recycle Bin items older than RecycleBinAgeDays, package
# manager caches (if ClearPackageCaches), and superseded Windows components.
@{
    Name    = 'Disk cleanup'
    Timeout = 90
    Run     = {
        $driveName = $env:SystemDrive.TrimEnd(':')
        $freeBefore = (Get-PSDrive $driveName).Free
        $days = $Settings.TempFileAgeDays
        $cutoff = (Get-Date).AddDays(-$days)

        # Deletes files older than the cutoff under each path (a folder or a single file); returns bytes freed.
        # Files in use can't be deleted and are skipped.
        function Remove-OldFiles([string[]]$Paths) {
            $bytes = 0
            foreach ($p in $Paths) {
                if (-not (Test-Path -LiteralPath $p)) { continue }
                foreach ($f in @(Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cutoff })) {
                    try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $bytes += $f.Length } catch { }
                }
            }
            $bytes
        }
        function Format-Size([double]$Bytes) { if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) } }

        # Only files older than a few days; newer ones may belong to running programs or pending updates.
        $groups = [ordered]@{
            'temp files'                     = @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))
            'Windows Update downloads'       = @(Join-Path $env:SystemRoot 'SoftwareDistribution\Download')
            'crash dumps and error reports'  = @(
                (Join-Path $env:LOCALAPPDATA 'CrashDumps'), (Join-Path $env:SystemRoot 'Minidump'), (Join-Path $env:SystemRoot 'MEMORY.DMP'),
                (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'), (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue'))
        }
        foreach ($g in $groups.GetEnumerator()) {
            $freed = Remove-OldFiles $g.Value
            Write-Host "Removed $(Format-Size $freed) of $($g.Key) older than $days days."
        }

        if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
            Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
            Write-Host 'Cleared the Delivery Optimization cache.'
        }

        # Recycle Bin: items deleted more than RecycleBinAgeDays ago (each item is a $R file plus a $I info file).
        if ($Settings.RecycleBinAgeDays -gt 0) {
            $binCutoff = (Get-Date).AddDays(-$Settings.RecycleBinAgeDays)
            $removed = 0; $bytes = 0
            foreach ($item in @((New-Object -ComObject Shell.Application).Namespace(10).Items())) {
                $deleted = $item.ExtendedProperty('System.Recycle.DateDeleted') -as [datetime]
                if (-not $deleted -or $deleted -ge $binCutoff) { continue }
                try {
                    $size = [double]$item.ExtendedProperty('Size')
                    Remove-Item -LiteralPath $item.Path -Recurse -Force -ErrorAction Stop
                    $info = Join-Path (Split-Path $item.Path) ((Split-Path $item.Path -Leaf) -replace '^\$R', '$I')
                    Remove-Item -LiteralPath $info -Force -ErrorAction SilentlyContinue
                    $removed++; $bytes += $size
                } catch { }
            }
            Write-Host "Emptied $removed Recycle Bin item(s) deleted over $($Settings.RecycleBinAgeDays) days ago ($(Format-Size $bytes))."
        }

        if ($Settings.ClearPackageCaches) {
            if (Test-Tool choco)  { choco cache remove }
            if (Test-Tool npm)    { npm cache verify }
            # These print harmless warnings (e.g. pip's "No matching packages" for an empty cache),
            # so only say what was cleared.
            if (Test-Tool yarn) { yarn cache clean *> $null; Write-Host 'Cleared the Yarn cache.' }
            # One pip cache is shared by every Python.
            $python = if (Test-Tool py) { 'py' } elseif (Test-Tool python) { 'python' }
            if ($python) { & $python -m pip cache purge *> $null; Write-Host 'Cleared the pip cache.' }
            # Only NuGet's download cache; the packages folder is what projects build from.
            if (Test-Tool dotnet) { dotnet nuget locals http-cache --clear *> $null; Write-Host 'Cleared the NuGet download cache.' }
            # Cache cleaning is a bonus - don't fail the step over it.
            $global:LASTEXITCODE = 0
        }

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
