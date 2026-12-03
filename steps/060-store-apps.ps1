# winget --all often skips Microsoft Store apps, so ask the Store itself to update them.
# Falls back to winget's msstore source if the Store's update scan can't be started.
@{
    Name = 'Microsoft Store apps'
    Run  = {
        try {
            $r = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' -ErrorAction Stop |
                Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop
            if ($r.ReturnValue -ne 0) { throw "update scan returned $($r.ReturnValue)" }
            Write-Host 'Store update scan started - Store apps update in the background.'
            Set-StepNote 'Store update scan started'
        } catch {
            Write-Host "Couldn't start the Store's own update scan ($_) - using winget instead."
            $wingetArgs = Get-WingetArgs
            $pinned = @(Add-WingetExclusions)
            try {
                winget upgrade --all --source msstore @wingetArgs | Tee-Object -Variable out
            } finally { Remove-WingetExclusions $pinned }
            Set-StepNote "$(Measure-Match $out 'Successfully installed') updated via winget"
        }
    }
}
