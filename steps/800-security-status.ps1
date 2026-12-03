# Reports the PC's main protections. Changes nothing: anything switched off is shown as a warning
# (antivirus, firewall, UAC) or in the note (Secure Boot, BitLocker), for you to decide about.
@{
    Name = 'Security status'
    Run  = {
        $status = [ordered]@{}

        # Antivirus as Windows Security Center sees it (covers third-party products too). In productState,
        # the 2nd byte says whether it is on (0x10/0x11) and the 3rd whether definitions are current (0x00).
        $av = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
        $avOn = @($av | Where-Object { ('{0:x6}' -f $_.productState).Substring(2, 2) -in '10', '11' })
        if ($avOn.Count) {
            $status['antivirus'] = ($avOn.displayName | Select-Object -Unique) -join ', '
            $stale = @($avOn | Where-Object { ('{0:x6}' -f $_.productState).Substring(4, 2) -ne '00' })
            if ($stale.Count) { Write-Warning "Antivirus definitions are out of date: $($stale.displayName -join ', ')" }
        } else {
            $status['antivirus'] = 'OFF'
            Write-Warning 'No antivirus is turned on.'
        }

        # Defender's real-time protection, when Defender is the active antivirus.
        $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
        if ($mp -and $mp.AntivirusEnabled -and -not $mp.RealTimeProtectionEnabled) {
            Write-Warning 'Microsoft Defender real-time protection is off.'
        }

        # Windows Firewall, unless another firewall product has taken over.
        $otherFirewall = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName FirewallProduct -ErrorAction SilentlyContinue |
            Where-Object { ('{0:x6}' -f $_.productState).Substring(2, 2) -in '10', '11' })
        $fwOff = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | Where-Object { -not $_.Enabled } | ForEach-Object Name)
        if ($otherFirewall.Count) { $status['firewall'] = ($otherFirewall.displayName | Select-Object -Unique) -join ', ' }
        elseif ($fwOff.Count) { $status['firewall'] = "OFF for $($fwOff -join ', ')"; Write-Warning "Windows Firewall is off for the $($fwOff -join ', ') profile(s)." }
        else { $status['firewall'] = 'on' }

        $lua = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue).EnableLUA
        if ($lua -eq 0) { $status['UAC'] = 'OFF'; Write-Warning 'User Account Control is turned off.' }

        try { $status['Secure Boot'] = if (Confirm-SecureBootUEFI -ErrorAction Stop) { 'on' } else { 'off' } }
        catch { $status['Secure Boot'] = 'not supported' }

        try {
            $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
            $status['BitLocker'] = "$($bl.ProtectionStatus)".ToLower()
        } catch { $status['BitLocker'] = 'not available' }

        $status.GetEnumerator() | ForEach-Object { Write-Host ("  {0,-12} {1}" -f $_.Key, $_.Value) }
        Set-StepNote (($status.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value)" }) -join ', ')
    }
}
