# Frees disk space: old temp files, the Windows Update and Delivery Optimization download caches,
# old crash dumps and error reports, Recycle Bin items older than RecycleBinAgeDays, package
# manager caches (if ClearPackageCaches), and superseded Windows components.
@{
    Name    = 'Disk cleanup'
    Phase = 'last'; Locks = 'servicing', 'disk'
    Timeout = 90
    Run     = {
        $driveName = $env:SystemDrive.TrimEnd(':')
        $freeBefore = (Get-PSDrive $driveName).Free
        $days = $Settings.TempFileAgeDays
        $cutoff = (Get-Date).AddDays(-$days)
        # What was removed, for the record kept in update-logs\Cleanup records (Save-CleanupRecord).
        $record = New-Object 'System.Collections.Generic.List[object]'

        # Deletes files older than the cutoff (Remove-OldFilesUnder) under each path (a folder or a single file); returns bytes freed.
        # Files in use can't be deleted and are skipped.
        function Remove-OldFiles([string[]]$Paths, [string]$Group) {
            $bytes = 0
            foreach ($p in $Paths) {
                foreach ($f in (Remove-OldFilesUnder $p $cutoff)) {
                    $bytes += $f.Length
                    $record.Add([pscustomobject]@{ Group = $Group; Path = $f.FullName; Bytes = [double]$f.Length })
                }
            }
            $bytes
        }

        # Only files older than a few days (by their changed and created dates both); newer ones may
        # belong to running programs or pending updates.
        # (Get-CleanupPaths in lib\helpers\Cleanup.ps1: the menu measures the same folders.)
        $groups = Get-CleanupPaths
        if ($env:TEMP -and -not (Test-SafeTempFolder $env:TEMP)) { Write-Warning "Left the temp folder alone: $env:TEMP is a whole drive, or doesn't look like a folder only for temporary files. (The TEMP setting of Windows names it.)" }
        foreach ($g in $groups.GetEnumerator()) {
            $freed = Remove-OldFiles $g.Value $g.Key
            Write-Host "Removed $(Format-Size $freed) of $($g.Key.ToLower()) older than $days days."
        }

        if (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue) {
            Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue
            Write-Host 'Cleared the Delivery Optimization cache.'
            $record.Add([pscustomobject]@{ Group = 'Caches'; Path = 'Delivery Optimization cache (all of it)'; Bytes = $null })
        }

        # Recycle Bin: items deleted more than RecycleBinAgeDays ago (each item is a $R file plus a $I info file).
        if ($Settings.RecycleBinAgeDays -gt 0) {
            $binCutoff = (Get-Date).AddDays(-$Settings.RecycleBinAgeDays)
            $removed = 0; $bytes = 0
            $items = try { @((New-Object -ComObject Shell.Application).Namespace(10).Items()) } catch { Write-Warning "Couldn't look into the Recycle Bin: $_" }
            foreach ($item in @($items | Where-Object { $_ })) {
                $deleted = $item.ExtendedProperty('System.Recycle.DateDeleted') -as [datetime]
                if (-not $deleted -or $deleted -ge $binCutoff) { continue }
                try {
                    $size = [double]$item.ExtendedProperty('Size')
                    Remove-Item -LiteralPath $item.Path -Recurse -Force -ErrorAction Stop
                    $info = Join-Path (Split-Path $item.Path) ((Split-Path $item.Path -Leaf) -replace '^\$R', '$I')
                    Remove-Item -LiteralPath $info -Force -ErrorAction SilentlyContinue
                    $removed++; $bytes += $size
                    $record.Add([pscustomobject]@{ Group = 'Recycle Bin'; Path = "$($item.ExtendedProperty('System.Recycle.DeletedFrom'))\$($item.Name) (deleted $($deleted.ToString('yyyy-MM-dd')))"; Bytes = $size })
                } catch { }
            }
            Write-Host "Emptied $removed Recycle Bin item(s) deleted over $($Settings.RecycleBinAgeDays) days ago ($(Format-Size $bytes))."
        }

        if ($Settings.ClearPackageCaches) {
            # Their sizes before, for the record.
            foreach ($c in @(Get-PackageCachePaths | Where-Object { $_.Cleared -and (Test-Path -LiteralPath $_.Path) })) {
                $size = [double](Measure-Files $c.Path).Bytes
                if ($size) { $record.Add([pscustomobject]@{ Group = 'Caches'; Path = "$($c.Name) (all of it): $($c.Path)"; Bytes = $size }) }
            }
            if (Test-Tool choco)  { choco cache remove }
            # npm reads its whole cache for this (half a minute for 3 GB) and rarely finds something to drop: once a month.
            $last = "$((Get-StepState 'npm-cache').Verified)" -as [datetime]
            if ((Test-Tool npm) -and (-not $last -or $last -lt (Get-Date).AddDays(-30))) {
                npm cache verify
                if ($LASTEXITCODE -eq 0) { Save-StepState 'npm-cache' @{ Verified = (Get-Date).ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } }
            }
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

        # Saved before the slowest part too: what is gone is on the list, whatever happens next.
        $saved = Save-CleanupRecord $record.ToArray() 'Not finished: old Windows components were still to be cleaned up.'

        # Windows refuses component cleanup while a restart is pending.
        if (Test-RestartPending) {
            Write-Host 'Skipped Windows component cleanup - a restart is pending. It will run next time.'
        } else {
            Write-Host 'Cleaning up superseded Windows components (can take several minutes)...'
            Dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet
            $record.Add([pscustomobject]@{ Group = 'Windows components'; Path = 'Superseded Windows components (DISM /StartComponentCleanup)'; Bytes = $null })
        }

        $freed = Format-Size ([math]::Max(0.0, [double]((Get-PSDrive $driveName).Free - $freeBefore)))   # 0 would round it
        Write-Host "Freed about $freed on ${driveName}:."
        $saved = Save-CleanupRecord $record.ToArray() "Freed about $freed on ${driveName}:." $saved
        if ($saved) { Write-Host "The list of what was removed: $saved" }
        Set-StepNote "freed about $freed"
    }
}
