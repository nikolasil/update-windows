# Every DuplicateFilesEveryDays days, looks for big files (100 MB or more) that are stored more than
# once on your drives - videos, disk images, installers, backups - and lists them by the space the
# extra copies take. Changes nothing. Windows' own folders, the Recycle Bin, where programs and games are
# installed (they ship identical files on purpose) and this script's driver backups and OneDrive are left out. Files count as the same when their size and samples of their content match.
@{
    Name    = 'Duplicate files'
    Phase = 'check'; Anytime = $true; After = 'Driver backup'; Locks = 'disk'
    Heavy   = $true   # waits for a run on the charger (LightRunOnBattery)
    Timeout = 60
    When    = { $Settings.DuplicateFilesEveryDays -gt 0 }
    Run     = {
        $last = Get-StepLastDone 'duplicate-files'
        if ($last -and $last.AddDays($Settings.DuplicateFilesEveryDays) -gt (Get-Date)) {
            Set-StepNote "not due until $($last.AddDays($Settings.DuplicateFilesEveryDays).ToString('yyyy-MM-dd'))"
            return
        }
        $drives = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Where-Object { $_.Size -gt 0 } | ForEach-Object DeviceID)
        # (Not OneDrive: a copy removed there is gone from the cloud and your other PCs too.)
        $skip = @(@(Join-Path $LogRoot 'Driver backups') + @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial) | Where-Object { $_ })
        $files = @(foreach ($d in $drives) { Write-Host "Looking at $d\ ..."; Get-LargeFiles "$d\" 100MB $skip -SkipApps })
        $dupes = @(Find-DuplicateFiles $files)
        Save-StepState 'duplicate-files' @{ Run = (Get-Date -Format 's'); Groups = @($dupes) }   # for the menu's window
        Save-StepDone 'duplicate-files'
        if (-not $dupes.Count) { Set-StepNote "no duplicates among $($files.Count) big files"; return }
        $wasted = ($dupes | Measure-Object Wasted -Sum).Sum
        Write-Host "Files stored more than once ($(Format-Size $wasted) in extra copies):"
        foreach ($g in $dupes | Select-Object -First 25) {
            Write-Host ("  {0} x {1}:" -f $g.Count, (Format-Size $g.Bytes))
            $g.Paths | ForEach-Object { Write-Host "      $_" }
        }
        if ($dupes.Count -gt 25) { Write-Host "  ... and $($dupes.Count - 25) more." }
        Set-StepNote "$($dupes.Count) file(s) stored more than once, $(Format-Size $wasted) in extra copies"
    }
}
