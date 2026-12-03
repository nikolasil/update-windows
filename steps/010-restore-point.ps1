# Creates a restore point before anything changes, with the space System Restore may use capped.
@{
    Name = 'Restore point'
    When = { $Settings.RestorePointMaxGB -gt 0 }
    Run  = {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        Checkpoint-Computer -Description "Before updates $(Get-Date -Format 'yyyy-MM-dd')" -RestorePointType MODIFY_SETTINGS `
            -WarningVariable rpWarning -WarningAction SilentlyContinue -ErrorAction Stop

        # Cap the space restore points can use; Windows deletes the oldest ones when it's full.
        $cap = "$($Settings.RestorePointMaxGB)GB"
        vssadmin resize shadowstorage /for=$env:SystemDrive /on=$env:SystemDrive /maxsize=$cap
        if ($LASTEXITCODE -ne 0) { Write-Warning "Couldn't limit restore point space to $cap."; $global:LASTEXITCODE = 0 }

        # Windows only allows one restore point per 24 hours and warns instead of making another.
        if ($rpWarning) { Set-StepNote "skipped - Windows allows one every 24 h (space capped at $cap)" }
        else { Set-StepNote "created (space capped at $cap)" }
    }
}
