# Updates modules installed from the PowerShell Gallery, except those in KeepPackages.
# Runs before Windows Update so PSWindowsUpdate is current when that step uses it.
@{
    Name = 'PowerShell modules'
    Phase = 'update'
    Run  = {
        $installed = @(Get-InstalledModule -ErrorAction SilentlyContinue)
        if (-not $installed.Count) { Set-StepNote 'none installed from the PowerShell Gallery'; return }
        Enable-Tls12

        $updated = @()
        foreach ($m in $installed) {
            if (Test-KeptPackage $m.Name) { Write-Host "Keeping $($m.Name) $($m.Version) (KeepPackages)."; continue }
            $latest = Find-Module -Name $m.Name -Repository $m.Repository -ErrorAction SilentlyContinue
            $have = $m.Version -as [version]; $new = $latest.Version -as [version]
            if ($have -and $new -and $new -gt $have) {
                Write-Host "Updating $($m.Name) $have -> $new"
                Update-Module -Name $m.Name -Force -ErrorAction Stop
                $updated += "$($m.Name) $new"
            }
        }
        if ($updated.Count) { Set-StepNote "updated $($updated -join ', ')" }
        else { Set-StepNote "all $($installed.Count) up to date" }
    }
    Check = {
        $installed = @(Get-InstalledModule -ErrorAction SilentlyContinue)
        if (-not $installed.Count) { Set-StepNote 'none installed from the PowerShell Gallery'; return }
        Enable-Tls12
        $available = @()
        foreach ($m in $installed) {
            if (Test-KeptPackage $m.Name) { continue }
            $latest = Find-Module -Name $m.Name -Repository $m.Repository -ErrorAction SilentlyContinue
            if (($latest.Version -as [version]) -gt ($m.Version -as [version])) {
                Write-Host "  $($m.Name) $($m.Version) -> $($latest.Version)"
                $available += $m.Name
            }
        }
        Set-StepNote $(if ($available.Count) { "$($available.Count) available" } else { 'up to date' })
    }
}
