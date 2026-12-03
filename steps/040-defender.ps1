# Updates Microsoft Defender's virus definitions.
@{
    Name = 'Defender definitions'
    Run  = {
        $before = (Get-MpComputerStatus).AntivirusSignatureVersion
        Update-MpSignature
        $after = (Get-MpComputerStatus).AntivirusSignatureVersion
        if ($before -ne $after) { Set-StepNote "$before -> $after" } else { Set-StepNote "already current ($after)" }
    }
    Check = {
        $s = Get-MpComputerStatus
        Set-StepNote "definitions $($s.AntivirusSignatureVersion), $($s.AntivirusSignatureAge) day(s) old"
    }
}
