# Your certificates that expire within CertificateWarnDays days (or just did) - ones you use to sign
# in, sign code or encrypt e-mail - unless they've been renewed, and when your Windows password
# expires (local accounts; a Microsoft account's password doesn't expire here). Changes nothing.
@{
    Name = 'Certificates and passwords'
    Phase = 'check'; Anytime = $true
    When = { $Settings.CertificateWarnDays -gt 0 }
    Run  = {
        $certs = @(Get-PersonalCertificates)
        $expiring = @(Select-ExpiringCertificates $certs $Settings.CertificateWarnDays)
        foreach ($c in $expiring) {
            $when = $c.NotAfter.ToString('yyyy-MM-dd')
            Write-Warning "$(if ($c.Expired) { 'Expired' } else { 'Expires' }) $when - a certificate of $($c.Store): $($c.Subject). Renew it, or remove it ($(if ($c.Store -eq 'yours') { 'certmgr.msc' } else { 'certlm.msc' })) if you don't use it."
        }
        $notes = @("$(@($certs | Where-Object HasPrivateKey).Count) certificate(s) of yours" + $(if ($expiring.Count) { ", $($expiring.Count) expiring" }))
        $me = Get-LocalUser -Name $env:USERNAME -ErrorAction SilentlyContinue
        if ($me -and "$($me.PrincipalSource)" -eq 'Local' -and $me.PasswordExpires) {
            $days = [math]::Floor(($me.PasswordExpires - (Get-Date)).TotalDays)
            Write-Host "Your Windows password expires on $($me.PasswordExpires.ToString('yyyy-MM-dd'))."
            if ($days -le 14) { Write-Warning "Your Windows password expires in $days day(s) - change it (Ctrl+Alt+Del > Change a password)." }
            $notes += "password expires in $days days"
        } elseif ($me) { Write-Host "Your Windows password doesn't expire$(if ("$($me.PrincipalSource)" -eq 'MicrosoftAccount') { ' (Microsoft account)' })." }
        Set-StepNote ($notes -join ', ')
    }
}
