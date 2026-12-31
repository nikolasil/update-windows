# Checks Windows' own files for damage and repairs them: SFC checks the system files and repairs
# them from the component store. DISM's repair of the component store (downloading good copies
# from Windows Update, the slow part) only runs when its quick check finds the store damaged, or
# when SFC can't repair something - then SFC runs again.
# Takes 10-30 minutes, so it only runs every SystemFileCheckEveryDays days (0 = never).
@{
    Name    = 'System file check'
    Phase = 'check'; Locks = 'servicing', 'wua', 'disk', 'network:shared'
    Heavy   = $true   # waits for a run on the charger (LightRunOnBattery)
    Timeout = 120
    When    = { $Settings.SystemFileCheckEveryDays -gt 0 }
    Run     = {
        $last = Get-StepLastDone 'system-file-check'
        $every = $Settings.SystemFileCheckEveryDays
        # Damage that couldn't be repaired: again within a week, and not forgotten until then.
        $broken = [bool](Get-StepState 'system-file-check').Broken
        if ($broken) { $every = [math]::Min(7, $every) }
        $advice = "Windows has damaged files that couldn't be repaired. Check the internet connection first: the repair downloads good copies. " +
                  "If it stays, on Windows 11: Settings > System > Recovery > 'Fix problems using Windows Update' (keeps your files and apps). Otherwise run the setup from Microsoft's Windows download page and choose to keep everything. (Details: C:\Windows\Logs\CBS\CBS.log)"
        if ($last -and ((Get-Date) - $last).TotalDays -lt $every) {
            $next = $last.AddDays($every).ToString('yyyy-MM-dd')
            Write-Host "Last check was on $($last.ToString('yyyy-MM-dd')); next one is due on $next."
            if ($broken) { Write-Warning $advice }
            Set-StepNote "$(if ($broken) { 'damaged files left unrepaired, ' })not due until $next"
            return
        }
        # Both tools refuse or give misleading results while a restart is pending.
        if (Test-RestartPending) {
            Write-Host 'Skipped - a restart is pending. It will run next time.'
            Set-StepNote 'skipped (restart pending)'
            return
        }

        # DISM's repair, only when needed.
        $repairStore = {
            Write-Host 'Repairing the Windows component store (DISM, can take a while)...'
            Dism.exe /Online /English /Cleanup-Image /RestoreHealth /Quiet
            if ($LASTEXITCODE -ne 0) { Write-Warning "DISM couldn't repair the component store (exit code $LASTEXITCODE)." }
            $global:LASTEXITCODE = 0
        }
        # SFC writes UTF-16 text, which arrives with a NUL between letters.
        $runSfc = {
            Write-Host 'Checking system files (SFC)...'
            $began = Get-Date
            $o = @(sfc.exe /scannow | ForEach-Object { $_ -replace "`0", '' } | Where-Object { $_.Trim() })
            $o | Where-Object { $_ -notmatch '^\s*Verification\s+\d+% complete' } | ForEach-Object { Write-Host $_ }
            $global:LASTEXITCODE = 0
            Get-SfcResult ($o -join ' ') $began
        }

        # DISM's quick check (seconds): is the component store damaged?
        Write-Host "Checking the Windows component store (DISM's quick check)..."
        $health = @(Dism.exe /Online /English /Cleanup-Image /CheckHealth) -join ' '
        $checkCode = $LASTEXITCODE
        $global:LASTEXITCODE = 0
        $repaired = $false
        if ($checkCode -ne 0 -or ($health -match 'repairable|corrupt' -and $health -notmatch 'No component store corruption detected')) {
            & $repairStore; $repaired = $true
        } else { Write-Host 'No damage found in the component store.' }

        $result = & $runSfc
        # SFC couldn't repair something: repair the store, then try again.
        if ($result -eq 'broken' -and -not $repaired) {
            & $repairStore
            $result = & $runSfc
        }
        $note = if ($result -eq 'fine') { 'no problems found' }
                elseif ($result -eq 'repaired') { 'repaired damaged files' }
                elseif ($result -eq 'broken') { Write-Warning $advice; 'damaged files left unrepaired' }
                else { Write-Host 'See C:\Windows\Logs\CBS\CBS.log for the result.'; 'finished - result in CBS.log' }
        $global:LASTEXITCODE = 0

        Save-StepDone 'system-file-check'
        Save-StepState 'system-file-check' @{ Broken = ($result -eq 'broken') }
        Set-StepNote $note
    }
}
