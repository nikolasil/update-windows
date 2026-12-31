# Backs up the installed third-party drivers before Windows Update can replace them, so a bad driver
# update can be undone. Only when the drivers changed since the last backup; keeps the newest
# DriverBackupsToKeep backups (0 = no backups), at most DriverBackupsMaxGB of them, in update-logs\Driver backups\<date>\.
# DriverBackupsCompress keeps each one as drivers.zip (about half the size); DriverBackupsSkipGraphics
# leaves out the graphics driver and its add-ons (the biggest part, and easy to download again).
# To put the drivers from a backup back (first unzip drivers.zip into that folder, if it's there):
#   pnputil /add-driver "update-logs\Driver backups\<date>\*.inf" /subdirs /install
@{
    Name    = 'Driver backup'
    Phase = 'prepare'; Locks = 'servicing'
    Timeout = 30
    When    = { $Settings.DriverBackupsToKeep -gt 0 }
    Run     = {
        $root = Join-Path $LogRoot 'Driver backups'
        $installed = @(Get-WindowsDriver -Online -ErrorAction Stop)
        $drivers = @($installed | ForEach-Object { "$($_.ProviderName) | $($_.ClassName) | $(Split-Path $_.OriginalFileName -Leaf) | $($_.Version)" } | Sort-Object)

        # Interrupted backups (no drivers.txt) go first: their space may be needed for this one.
        Get-DriverBackupFolders $root | Where-Object { -not (Test-Path -LiteralPath (Join-Path $_.FullName 'drivers.txt')) } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        $last = Get-DriverBackupFolders $root | Sort-Object Name | Select-Object -Last 1
        $lastList = if ($last) { @(Get-Content -LiteralPath (Join-Path $last.FullName 'drivers.txt') -ErrorAction SilentlyContinue) }
        if ($last -and $lastList.Count -and -not (Compare-Object $lastList $drivers)) {
            Write-Host "The $($drivers.Count) drivers are the same as in the backup from $($last.Name) - nothing to back up."
            $note = "unchanged since $($last.Name)"
        } else {
            $dir = Join-Path $root (Get-Date -Format 'yyyy-MM-dd_HHmmss')
            New-Item -ItemType Directory -Force -Path $dir | Out-Null
            Write-Host "Backing up $($drivers.Count) drivers to $dir ..."
            try {
                $export = Join-Path $dir 'drivers'
                New-Item -ItemType Directory -Force -Path $export | Out-Null
                Export-WindowsDriver -Online -Destination $export -ErrorAction Stop | Out-Null
                if ($Settings.DriverBackupsSkipGraphics) {
                    $skip = @(Get-GraphicsDriverFolders $installed)
                    foreach ($s in $skip) { Remove-Item -LiteralPath (Join-Path $export $s) -Recurse -Force -ErrorAction SilentlyContinue }
                    if ($skip.Count) { Write-Host "Left out the graphics driver ($($skip.Count) folder(s); DriverBackupsSkipGraphics)." }
                }
                if ($Settings.DriverBackupsCompress) {
                    Write-Host 'Compressing the backup...'
                    Add-Type -AssemblyName System.IO.Compression.FileSystem
                    [IO.Compression.ZipFile]::CreateFromDirectory($export, (Join-Path $dir 'drivers.zip'), [IO.Compression.CompressionLevel]::Optimal, $false)
                    Remove-Item -LiteralPath $export -Recurse -Force
                }
                # Written last, so an interrupted backup isn't taken for a complete one.
                Set-Content -LiteralPath (Join-Path $dir 'drivers.txt') -Value $drivers -Encoding UTF8
            } catch {
                Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue   # half a backup only takes up space
                throw
            }
            $note = "$($drivers.Count) drivers backed up"
        }

        # The oldest beyond DriverBackupsToKeep or DriverBackupsMaxGB go.
        $backups = @(Get-DriverBackups $root)
        $old = @(Select-OldDriverBackups $backups $Settings.DriverBackupsToKeep $Settings.DriverBackupsMaxGB)
        foreach ($o in $old) { Write-Host "Removing the old backup from $($o.Name) ($(Format-Size $o.Bytes))."; Remove-Item -LiteralPath $o.Path -Recurse -Force -ErrorAction SilentlyContinue }
        $kept = @($backups | Where-Object { $old -notcontains $_ })
        Save-DriverBackupsState $LogRoot $kept
        $size = Format-Size ($kept | Measure-Object Bytes -Sum).Sum
        Set-StepNote "$note; $($kept.Count) backup(s), $size$(if ($old.Count) { ", $($old.Count) old one(s) removed" })"
    }
}
