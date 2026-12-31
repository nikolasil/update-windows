# What is using the disk space. Changes nothing. Measuring the folders takes 10 to 30 seconds on an SSD.
# - TrackFolderGrowth: measures the folders on every local drive (two levels deep) and lists those
#   that grew by FolderGrowthMinGB or more since the last run. A drop in free space then says
#   where the space went. The sizes are kept in update-logs\state\folder-sizes.json.
# - When C: has less than LargeFolderReportBelowGB free (0 = never), lists its biggest folders, and
#   the big games on it that would fit on another drive, with how to move them.
@{
    Name    = 'Disk space report'
    Phase = 'check'; Locks = 'disk'   # after the updates: it says where the space went that they took
    Timeout = 30
    When    = { $Settings.TrackFolderGrowth -or $Settings.LargeFolderReportBelowGB -gt 0 }
    Run     = {
        $stateDir = Join-Path $LogRoot 'state'
        $sizesPath = Join-Path $stateDir 'folder-sizes.json'
        $old = @{}; $oldWhen = $null
        if (Test-Path -LiteralPath $sizesPath) {
            try {
                $saved = Get-Content -LiteralPath $sizesPath -Raw | ConvertFrom-Json
                $oldWhen = $saved.Run
                foreach ($d in $saved.Drives.PSObject.Properties) {
                    $map = @{}; foreach ($f in $d.Value.PSObject.Properties) { $map[$f.Name] = [double]$f.Value }
                    $old[$d.Name] = $map
                }
            } catch { Write-Host "(Couldn't read the folder sizes from the last run: $_)" }
        }

        $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } |
            Sort-Object { $_.DeviceID -ne $env:SystemDrive }, DeviceID)
        if (-not $Settings.TrackFolderGrowth) { $drives = @($drives | Where-Object DeviceID -eq $env:SystemDrive) }

        # The drives to measure, all at once (Get-FolderSizesAll): every one with TrackFolderGrowth,
        # else only C: when it's low.
        $lowC = { param($d) $d.DeviceID -eq $env:SystemDrive -and $Settings.LargeFolderReportBelowGB -gt 0 -and [math]::Round($d.FreeSpace / 1GB, 1) -lt $Settings.LargeFolderReportBelowGB }
        $toMeasure = @($drives | Where-Object { $Settings.TrackFolderGrowth -or (& $lowC $_) } | ForEach-Object { "$($_.DeviceID)\" })
        if ($toMeasure.Count) { Write-Host "Measuring the folders on $($toMeasure -join ', ') (all at once)..." }
        $measured = Get-FolderSizesAll $toMeasure

        $notes = @(); $grown = @(); $new = @{}
        foreach ($d in $drives) {
            $drive = $d.DeviceID
            $freeGB = [math]::Round($d.FreeSpace / 1GB, 1)
            $low = $drive -eq $env:SystemDrive -and $Settings.LargeFolderReportBelowGB -gt 0 -and $freeGB -lt $Settings.LargeFolderReportBelowGB
            if (-not $Settings.TrackFolderGrowth -and -not $low) {
                Write-Host "$freeGB GB free on $drive - no need to look for big folders."
                $notes += "$freeGB GB free"
                continue
            }
            $sizes = $measured["$drive\"]
            $map = @{}; foreach ($k in $sizes.Keys) { $map[$k] = $sizes[$k] }
            $new[$drive] = $map
            if ($low) {
                Write-Warning "Only $freeGB GB free on $drive."
                $top = @(Show-BiggestFolders "$drive\" -Sizes $sizes)
                $notes += "$drive $freeGB GB free; biggest: $(($top | Select-Object -First 3 | ForEach-Object { "$(Split-Path $_.Key -Leaf) $(Format-Size $_.Value)" }) -join ', ')"
                $games = @(Select-GamesToMove @(Get-InstalledProgramFolders) @($drives | ForEach-Object { [pscustomobject]@{ Drive = $_.DeviceID; FreeBytes = [double]$_.FreeSpace } }))
                if ($games.Count) {
                    Write-Host "Games on $drive that would fit on another drive:"
                    foreach ($g in $games) { Write-Host ("  {0,-40} {1,9} -> {2}  ({3})" -f $g.Name, (Format-Size $g.Bytes), $g.To, $g.How) }
                    $notes += "$($games.Count) game(s) could move, $(Format-Size ($games | Measure-Object Bytes -Sum).Sum)"
                }
            }
            if ($Settings.TrackFolderGrowth -and $old.ContainsKey($drive)) {
                $g = @(Compare-FolderSizes $old[$drive] $map ([double]$Settings.FolderGrowthMinGB * 1GB))
                foreach ($x in $g) { Write-Host ("  grew {0,9}  {1}" -f (Format-Size $x.Bytes), $x.Path) }
                $grown += $g
            }
        }

        if ($Settings.TrackFolderGrowth) {
            New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
            # Keep drives not measured this time (e.g. an unplugged one) for when they're back.
            foreach ($k in $old.Keys) { if (-not $new.ContainsKey($k)) { $new[$k] = $old[$k] } }
            @{ Run = (Get-Date -Format 's'); Drives = $new } | ConvertTo-Json -Depth 4 -Compress | ForEach-Object { Write-FileSafely $sizesPath $_ }
            # For update.ps1: a drop in free space names the folders that grew.
            @{ Run = (Get-Date -Format 's'); Grown = @($grown | ForEach-Object { @{ Path = $_.Path; GB = [math]::Round($_.Bytes / 1GB, 1) } }) } |
                ConvertTo-Json -Depth 4 | ForEach-Object { Write-FileSafely (Join-Path $stateDir 'folder-growth.json') $_ }

            if (-not $old.Count) { $notes += 'folder sizes saved; the next run shows what grew' }
            elseif ($grown.Count) {
                Write-Host "(Compared with $oldWhen.)"
                $notes += "grew: $(($grown | Sort-Object { $_.Bytes } -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Path) +$(Format-Size $_.Bytes)" }) -join ', ')"
            } else {
                Write-Host "No folder grew by $($Settings.FolderGrowthMinGB) GB or more since $oldWhen."
                $notes += 'no folder grew much'
            }
        }
        Set-StepNote ($notes -join '; ')
    }
}
