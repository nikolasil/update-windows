# Store apps: asks the Store itself to update them (in the background), then has winget update the
# ones it can from its msstore source right away - the Store's own scan can take hours to get to them.
# If the Store's scan can't be started, winget does it all. Apps winget lists but can't update ("does
# not apply to your system": only the Store may) are named as still waiting for the Store.
@{
    Name = 'Microsoft Store apps'
    Run  = {
        $notes = @()
        try {
            $r = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
                Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop
            if ($r.ReturnValue -ne 0) { throw "update scan returned $($r.ReturnValue)" }
            Write-Host 'Store update scan started - the Store updates its apps in the background.'
            $notes += 'Store update scan started'
        } catch {
            Write-Host "Couldn't start the Store's own update scan ($_)."
        }
        if (Test-Tool winget) {
            Write-Host 'Updating Store apps through winget...'
            $wingetArgs = Get-WingetArgs
            $pinned = @(Add-WingetExclusions)
            try {
                winget upgrade --all --source msstore @wingetArgs | Tee-Object -Variable out
            } finally { Remove-WingetExclusions $pinned }
            # winget exits with an error when there was nothing to update from msstore, too.
            $global:LASTEXITCODE = 0
            $n = Measure-Match $out 'Successfully installed'
            $failed = Measure-Match $out 'Installer failed|failed with exit code'
            if ($failed) { Write-Warning "$failed Store app update(s) through winget failed - the Store's own scan may still get to them." }
            $notes += "$n updated via winget$(if ($failed) { ", $failed failed" })"
            # What's still behind, for the Store to do.
            $listed = @(Get-WingetUpgrades '--source', 'msstore')
            $problem = Get-WingetListProblem $listed $LASTEXITCODE
            $behind = @(ConvertFrom-WingetTable $listed)
            $global:LASTEXITCODE = 0
            # For the "Store apps, second look" step near the end of the run.
            if ($problem) { $notes += "couldn't see what still waits" }   # the list from before stays
            else { Save-StepState 'store-waiting' @(Merge-StoreWaiting (Get-StepState 'store-waiting') $behind) }
            if ($behind.Count) {
                Write-Host ''
                Write-Host "Waiting for the Store (winget can't update $(if ($behind.Count -eq 1) { 'it' } else { 'them' }) here):"
                foreach ($b in $behind) { Write-Host "  $($b.Name) $($b.Version) -> $($b.Available)" }
                Write-Host "The Store's own scan should get to them (they're checked again near the end of the run); to do it now, open the Store's Downloads (ms-windows-store://downloadsandupdates) and press Get updates."
                $notes += "waiting for the Store: $(($behind | ForEach-Object { $_.Name }) -join ', ')"
            }
        }
        Set-StepNote $(if ($notes.Count) { $notes -join ', ' } else { 'nothing could be started' })
    }
}
