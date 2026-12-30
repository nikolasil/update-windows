# Creates a restore point before anything changes, with the space System Restore may use capped.
@{
    Name = 'Restore point'
    When = { $Settings.RestorePointMaxGB -gt 0 }
    Run  = {
        $has = Get-RestorePointSpace   # before Windows sets a limit of its own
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
        if ($rpWarning) { Set-StepNote "skipped - Windows allows one every 24 h (space capped at $cap)" }
        else { Set-StepNote "created (space capped at $cap)" }
    }
}
