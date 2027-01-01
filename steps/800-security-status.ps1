# Reports the PC's main protections. Changes nothing: anything switched off is shown as a warning
# (antivirus, tamper protection, firewall, UAC, the Guest account, SMBv1) or in the note (Secure
# Boot, BitLocker, Remote Desktop), for you to decide about. Also warns about administrator
# accounts and unsigned drivers that weren't there at the last run.
@{
    Name = 'Security status'
    Phase = 'check'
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

        # Defender's real-time protection, when Defender is the active antivirus. (Beside another one it can go on in a
        # passive mode, without real-time protection: that's as it should be.)
        $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
        $inCharge = $mp -and $mp.AntivirusEnabled -and -not ($avOn.Count -and "$($mp.AMRunningMode)" -match 'Passive|EDR Block')
        if ($inCharge -and -not $mp.RealTimeProtectionEnabled) {
            Write-Warning 'Microsoft Defender real-time protection is off.'
        }
        # Tamper protection stops other programs from switching Defender off.
        if ($inCharge -and $mp.IsTamperProtected -eq $false) {
            Write-Warning 'Microsoft Defender tamper protection is off (Windows Security > Virus & threat protection settings).'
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
        # Off, or "not supported" because Windows starts the old way: how to turn it on.
        if ($status['Secure Boot'] -ne 'on') { Get-SecureBootAdvice (Get-SecureBootReadiness) | ForEach-Object { Write-Host $_ } }

        try {
            $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
            $status['BitLocker'] = "$($bl.ProtectionStatus)".ToLower()
        } catch { $status['BitLocker'] = 'not available' }

        # The built-in Guest account lets anyone sign in without a password.
        $guest = Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { "$($_.SID)" -like '*-501' }
        if ($guest.Enabled) { $status['Guest account'] = 'ON'; Write-Warning 'The Guest account is switched on.' }

        # SMBv1: the old file-sharing protocol WannaCry spread through.
        try {
            if ((Get-SmbServerConfiguration -ErrorAction Stop).EnableSMB1Protocol) {
                $status['SMBv1'] = 'ON'; Write-Warning 'SMBv1 file sharing is on - switch it off unless a very old device needs it.'
            }
        } catch { }

        $rdp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -ErrorAction SilentlyContinue).fDenyTSConnections
        if ($rdp -eq 0) { $status['Remote Desktop'] = 'on' }

        # Administrators and unsigned drivers: new ones since the last run get a warning.
        $admins = @(Get-AdminAccounts)
        $drivers = @(Get-UnsignedDrivers)
        $old = Get-StepState 'security'
        if ($null -ne $old) {
            foreach ($a in @($admins | Where-Object { $_ -notin @($old.Admins) })) { Write-Warning "New administrator account: $a" }
            foreach ($d in @($drivers | Where-Object { $_ -notin @($old.UnsignedDrivers) })) { Write-Warning "New unsigned driver: $d" }
        }
        Save-StepState 'security' @{ Admins = $admins; UnsignedDrivers = $drivers }
        $status['admins'] = $admins.Count
        if ($drivers.Count) {
            $status['unsigned drivers'] = $drivers.Count
            Write-Host 'Unsigned drivers:'; $drivers | ForEach-Object { Write-Host "  $_" }
        }

        $status.GetEnumerator() | ForEach-Object { Write-Host ("  {0,-12} {1}" -f $_.Key, $_.Value) }
        Set-StepNote (($status.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value)" }) -join ', ')
    }
}
