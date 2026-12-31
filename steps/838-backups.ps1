# Whether your files are backed up: OneDrive folder backup (Desktop, Documents, Pictures), File
# History, and how old the newest system image (Windows Backup) is. Warns when none of them covers
# your documents (a system image only counts when it's newer than BackupMaxAgeDays). Changes nothing.
@{
    Name = 'Backups'
    Phase = 'check'; Anytime = $true
    Parallel = $true
    When = { $Settings.BackupMaxAgeDays -gt 0 }
    Run  = {
        $state = Get-BackupState
        $f = Get-BackupFindings $state $Settings.BackupMaxAgeDays
        $f.Lines | ForEach-Object { Write-Host $_ }
        if ($f.Warning) { Write-Warning $f.Warning }
        $parts = @()
        if (@($state.OneDriveFolders).Count) { $parts += "OneDrive: $(@($state.OneDriveFolders) -join ', ')" }
        if ($state.FileHistory) { $parts += if ($state.FileHistoryLast) { "File History, last on $($state.FileHistoryLast.ToString('yyyy-MM-dd'))" } else { 'File History on' } }
        if ($state.SystemImage) { $parts += "system image from $($state.SystemImage.ToString('yyyy-MM-dd'))" }
        Set-StepNote $(if ($parts.Count) { $parts -join ', ' } else { 'no backups found' })
    }
}
