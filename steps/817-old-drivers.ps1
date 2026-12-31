# Lists the old versions of drivers that Windows keeps in its driver store after installing newer
# ones (graphics drivers leave a gigabyte or more each time), and with RemoveOldDrivers removes them.
# The two newest versions of each driver stay, so Device Manager's Roll Back Driver has one to go to.
# Windows refuses to remove one a device still uses, so only the unused go. The menu's "Old
# driver versions" removes the ones you tick.
@{
    Name    = 'Old driver versions'
    Phase = 'check'; Locks = 'servicing'
    Timeout = 20
    Run     = {
        $old = @(Select-OldDrivers @(Get-ThirdPartyDrivers))
        # What gets removed comes from Windows itself, not from the list it kept.
        if ($old.Count -and $Settings.RemoveOldDrivers) { $old = @(Select-OldDrivers @(Get-ThirdPartyDrivers -Fresh)) }
        if (-not $old.Count) { Set-StepNote 'no old driver versions'; return }
        $total = ($old | Measure-Object Bytes -Sum).Sum
        Write-Host "Old versions of drivers in the driver store ($(Format-Size $total)):"
        foreach ($d in $old) { Write-Host ("  {0,-32} {1,-18} {2,-14} {3,9}  {4}" -f $d.Name, $d.Version, $d.Class, (Format-Size $d.Bytes), $d.Provider) }
        if (-not $Settings.RemoveOldDrivers) {
            Write-Host 'The menu''s "Old driver versions" (Clean up) removes them (or set RemoveOldDrivers).'
            Set-StepNote "$($old.Count) old driver version(s), $(Format-Size $total)"
            return
        }
        $freed = 0; $kept = @()
        foreach ($d in $old) {
            $why = Remove-DriverPackage $d.Published
            if ($why) { Write-Host "Kept $($d.Name) $($d.Version): $why"; $kept += $d }
            else { Write-Host "Removed $($d.Name) $($d.Version) ($(Format-Size $d.Bytes))."; $freed += $d.Bytes }
        }
        Set-StepNote "removed $($old.Count - $kept.Count) old driver version(s), freed $(Format-Size $freed)$(if ($kept.Count) { "; $($kept.Count) still in use" })"
    }
}
