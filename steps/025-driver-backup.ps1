# Backs up the installed third-party drivers before Windows Update can replace them, so a bad driver
# update can be undone. Only when the drivers changed since the last backup; keeps the newest
# DriverBackupsToKeep backups (0 = no backups), at most DriverBackupsMaxGB of them, in update-logs\Driver backups\<date>\.
# To put the drivers from a backup back:
#   pnputil /add-driver "update-logs\Driver backups\<date>\*.inf" /subdirs /install
@{
    Name    = 'Driver backup'
    Timeout = 30
    When    = { $Settings.DriverBackupsToKeep -gt 0 }
    Run     = {
        $root = Join-Path $LogRoot 'Driver backups'
        $drivers = @(Get-WindowsDriver -Online -ErrorAction Stop |
            ForEach-Object { "$($_.ProviderName) | $($_.ClassName) | $(Split-Path $_.OriginalFileName -Leaf) | $($_.Version)" } | Sort-Object)

        $last = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
        $lastList = if ($last) { @(Get-Content -LiteralPath (Join-Path $last.FullName 'drivers.txt') -ErrorAction SilentlyContinue) }
        if ($last -and $lastList.Count -and -not (Compare-Object $lastList $drivers)) {
            Write-Host "The $($drivers.Count) drivers are the same as in the backup from $($last.Name) - nothing to back up."
            $note = "unchanged since $($last.Name)"
        } else {
            $dir = Join-Path $root (Get-Date -Format 'yyyy-MM-dd_HHmmss')
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Write-Host "Backing up $($drivers.Count) drivers to $dir ..."
            Export-WindowsDriver -Online -Destination $dir -ErrorAction Stop | Out-Null
            # Written last, so an interrupted backup isn't taken for a complete one.
            Set-Content -LiteralPath (Join-Path $dir 'drivers.txt') -Value $drivers -Encoding UTF8
            $note = "$($drivers.Count) drivers backed up"
        }

        # Interrupted backups (no drivers.txt) go first, then the oldest beyond DriverBackupsToKeep
        # or DriverBackupsMaxGB.
        Get-ChildItem -LiteralPath $root -Directory | Where-Object { -not (Test-Path -LiteralPath (Join-Path $_.FullName 'drivers.txt')) } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        $backups = @(Get-DriverBackups $root)
        $old = @(Select-OldDriverBackups $backups $Settings.DriverBackupsToKeep $Settings.DriverBackupsMaxGB)
        foreach ($o in $old) { Write-Host "Removing the old backup from $($o.Name) ($(Format-Size $o.Bytes))."; Remove-Item -LiteralPath $o.Path -Recurse -Force -ErrorAction SilentlyContinue }
        $kept = @($backups | Where-Object { $old -notcontains $_ })
        Save-DriverBackupsState $LogRoot $kept
        $size = Format-Size ($kept | Measure-Object Bytes -Sum).Sum
        Set-StepNote "$note; $($kept.Count) backup(s), $size$(if ($old.Count) { ", $($old.Count) old one(s) removed" })"
    }
}
