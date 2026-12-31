# Warns when what decides where your web traffic goes changes since the last run: the hosts file,
# the DNS servers of each network adapter, and the proxy. Adware and some malware change these to
# send you to other sites; so do VPNs and some apps on purpose. Changes nothing.
@{
    Name = 'Hosts file and DNS'
    Phase = 'check'
    Parallel = $true
    When = { $Settings.CheckHostsAndDns }
    Run  = {
        $now = Get-NetworkRedirects
        Write-Host "Hosts file: $(if ($now.Hosts.Count) { "$($now.Hosts.Count) entr$(if ($now.Hosts.Count -eq 1) { 'y' } else { 'ies' })" } else { 'no entries' })"
        $now.Hosts | Select-Object -First 30 | ForEach-Object { Write-Host "  $_" }
        Write-Host 'DNS servers:'
        $now.Dns | ForEach-Object { Write-Host "  $_" }
        Write-Host "Proxy: $(if ($now.Proxy) { $now.Proxy } else { 'none' })"
        $old = Get-StepState 'hosts-dns'
        $changes = @()
        if ($null -ne $old) {
            $diff = Compare-NetworkRedirects @{ Hosts = @($old.Hosts); Dns = @($old.Dns); Proxy = "$($old.Proxy)" } $now
            foreach ($c in $diff.Notes) { Write-Host $c }
            foreach ($c in $diff.Warnings) { Write-Warning $c }
            $changes = @($diff.Warnings) + @($diff.Notes)
        } else {
            Write-Host 'First check: from now on, changes are pointed out.'
        }
        Save-StepState 'hosts-dns' ([pscustomobject]$now)
        Set-StepNote ("$($now.Hosts.Count) hosts entr$(if ($now.Hosts.Count -eq 1) { 'y' } else { 'ies' }), proxy: $(if ($now.Proxy) { 'on' } else { 'none' })" +
                      $(if ($changes.Count) { "; $($changes.Count) change(s)" }))
    }
}
