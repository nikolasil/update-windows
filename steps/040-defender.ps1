# Updates Microsoft Defender's virus definitions, when Defender is the antivirus in charge.
@{
    Name = 'Defender definitions'
    Phase = 'update'; After = 'Windows Update'; Locks = 'wua'   # both bring the definitions
    Run  = {
        $s = try { Get-MpComputerStatus -ErrorAction Stop } catch { $why = $_; $null }
        $other = if (-not $s) { Get-OtherAntivirus }
        if (-not $s -and -not $other) { throw $why }
        if (-not $s.AntivirusEnabled) { Set-StepNote "skipped ($(if ($other) { $other } else { 'another antivirus' }) is in charge)"; return }
        $before = $s.AntivirusSignatureVersion
        try { Update-MpSignature -ErrorAction Stop }
        catch {
            Write-Warning "Defender's virus definitions weren't updated: $($_.Exception.Message.Trim()) Windows Update brings them too."
            Set-StepNote "not updated (still $before, $($s.AntivirusSignatureAge) day(s) old)"
            return
        }
        $after = (Get-MpComputerStatus).AntivirusSignatureVersion
        if ($before -ne $after) { Set-StepNote "$before -> $after" } else { Set-StepNote "already current ($after)" }
    }
    Check = {
        $s = try { Get-MpComputerStatus -ErrorAction Stop } catch { $null }
        Set-StepNote $(if ($s.AntivirusEnabled) { "definitions $($s.AntivirusSignatureVersion), $($s.AntivirusSignatureAge) day(s) old" } else { "Defender isn't in charge" })
    }
}
