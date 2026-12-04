# Checks Windows' own files for damage and repairs them: DISM repairs the component store
# (downloading good copies from Windows Update), then SFC repairs system files from it.
# Takes 10-30 minutes, so it only runs every SystemFileCheckEveryDays days (0 = never).
@{
    Name    = 'System file check'
    Heavy   = $true   # waits for a run on the charger (LightRunOnBattery)
    Timeout = 120
    When    = { $Settings.SystemFileCheckEveryDays -gt 0 }
    Run     = {
        $last = Get-StepLastDone 'system-file-check'
        $every = $Settings.SystemFileCheckEveryDays
        if ($last -and ((Get-Date) - $last).TotalDays -lt $every) {
            $next = $last.AddDays($every).ToString('yyyy-MM-dd')
            Write-Host "Last check was on $($last.ToString('yyyy-MM-dd')); next one is due on $next."
            Set-StepNote "not due until $next"
            return
        }
        # Both tools refuse or give misleading results while a restart is pending.
        if (Test-RestartPending) {
            Write-Host 'Skipped - a restart is pending. It will run next time.'
            Set-StepNote 'skipped (restart pending)'
            return
        }

        Write-Host 'Repairing the Windows component store (DISM, can take a while)...'
        Dism.exe /Online /Cleanup-Image /RestoreHealth /Quiet
        if ($LASTEXITCODE -ne 0) { Write-Warning "DISM couldn't repair the component store (exit code $LASTEXITCODE)."; $global:LASTEXITCODE = 0 }

        Write-Host 'Checking system files (SFC)...'
        # SFC writes UTF-16 text, which arrives with a NUL between letters.
        $out = @(sfc.exe /scannow | ForEach-Object { $_ -replace "`0", '' } | Where-Object { $_.Trim() })
        $out | Where-Object { $_ -notmatch '^\s*Verification\s+\d+% complete' } | ForEach-Object { Write-Host $_ }
        $text = $out -join ' '
        $note = if ($text -match 'did not find any integrity violations') { 'no problems found' }
                elseif ($text -match 'found corrupt files and successfully repaired') { 'repaired damaged files' }
                elseif ($text -match 'unable to fix') { Write-Warning 'SFC found damaged files it could not repair - see C:\Windows\Logs\CBS\CBS.log.'; 'damaged files left unrepaired' }
                # Unknown wording (e.g. Windows in another language): leave it to the log.
                else { Write-Host 'See C:\Windows\Logs\CBS\CBS.log for the result.'; 'finished - result in CBS.log' }
        $global:LASTEXITCODE = 0

        Save-StepDone 'system-file-check'
        Set-StepNote $note
    }
}
