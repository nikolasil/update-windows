# Creates a restore point before anything changes, with the space System Restore may use capped.
@{
    Name = 'Restore point'
    Phase = 'prepare'
    When = { $Settings.RestorePointMaxGB -gt 0 }
    Run  = {
        $has = Get-RestorePointSpace   # before Windows sets a limit of its own
        # When the space for them is full, Windows may throw them all away, and says so only in its log.
        $seen = "$((Get-StepState 'restore-points').Looked)" -as [datetime]
        $lost = @(Get-LostRestorePoints $(if ($seen) { $seen } else { (Get-Date).AddDays(-7) }))
        Save-StepState 'restore-points' @{ Looked = (Get-Date).ToString('s') }
        if ($lost.Count) {
            Write-Warning "Windows threw away all restore points on $env:SystemDrive on $(($lost | ForEach-Object { $_.ToString('d MMMM', [Globalization.CultureInfo]::InvariantCulture) } | Select-Object -Unique) -join ', '): they may not use enough space. Allow more: Space for System Restore, in the settings."
        }
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description "Before updates $(Get-Date -Format 'yyyy-MM-dd')" -RestorePointType MODIFY_SETTINGS `
            -WarningVariable rpWarning -WarningAction SilentlyContinue -ErrorAction Stop

        # Cap the space restore points can use; Windows deletes the oldest ones when it's full.
        # A PC that allows more keeps that, unless you chose the setting yourself: a lower limit deletes old points.
        $cap = "$($Settings.RestorePointMaxGB)GB"
        if ($has -gt $Settings.RestorePointMaxGB -and $Settings.RestorePointMaxGB -eq 5) {
            Write-Host "Restore points may use more than $cap here already; left as it is."
            $cap = if ($has -ge 1PB / 1GB) { 'nothing' } else { "$([math]::Round($has))GB" }
        } else {
            vssadmin resize shadowstorage /for=$env:SystemDrive /on=$env:SystemDrive /maxsize=$cap
            if ($LASTEXITCODE -ne 0) { Write-Warning "Couldn't limit restore point space to $cap."; $global:LASTEXITCODE = 0 }
        }

        # Windows only allows one restore point per 24 hours and warns instead of making another.
        if ($rpWarning) {
            $last = Get-LastRestorePoint
            Set-StepNote "$(if ($last) { "the one from $($last.ToString('yyyy-MM-dd HH:mm')) has to do" } else { 'skipped' }) - Windows allows one every 24 h (space capped at $cap)"
        }
        else { Set-StepNote "created (space capped at $cap)" }
    }
}
