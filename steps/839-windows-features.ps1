# Lists the Windows optional features that are on but most PCs don't need (old, insecure or for
# servers). Changes nothing: turn one off in "Turn Windows features on or off", or with the
# command shown.
@{
    Name    = 'Windows features'
    Phase = 'check'; Locks = 'servicing'
    Parallel = $true
    Timeout = 10
    When    = { $Settings.CheckWindowsFeatures }
    Run     = {
        $on = @(Get-WindowsOptionalFeature -Online -ErrorAction Stop | Where-Object State -eq 'Enabled' | ForEach-Object FeatureName)
        $inUse = @()
        if ($on -contains 'Microsoft-Hyper-V-All' -and (Get-Command Get-VM -ErrorAction SilentlyContinue) -and @(Get-VM -ErrorAction SilentlyContinue).Count) { $inUse += 'Microsoft-Hyper-V-All' }
        $extra = @(Select-UnneededFeatures $on $inUse)
        Write-Host "$($on.Count) optional features on."
        if (-not $extra.Count) { Set-StepNote "$($on.Count) on, none unneeded"; return }
        Write-Host 'On, but most PCs do without:'
        foreach ($f in $extra) {
            Write-Host "  $($f.Label): $($f.Why)."
            Write-Host "      Disable-WindowsOptionalFeature -Online -FeatureName $($f.Feature)"
        }
        Set-StepNote "$($extra.Count) probably unneeded: $(($extra | ForEach-Object Label) -join ', ')"
    }
}
