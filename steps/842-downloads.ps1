# Lists what in your Downloads folder could go: installers of apps that are installed now, and files
# of 100 MB or more not changed in DownloadsOldDays days. Changes nothing.
@{
    Name = 'Downloads folder'
    Phase = 'check'
    Parallel = $true
    When = { $Settings.DownloadsOldDays -gt 0 }
    Run  = {
        $folder = Get-DownloadsFolder
        if (-not (Test-Path -LiteralPath $folder)) { Set-StepNote 'no Downloads folder'; return }
        $files = @(Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue | ForEach-Object {
            $product = switch ($_.Extension.ToLowerInvariant()) {
                '.exe' { $_.VersionInfo.ProductName }
                '.msi' { Get-MsiProductName $_.FullName }
            }
            [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; Bytes = [double]$_.Length; Date = $_.LastWriteTime; Product = "$product".Trim() }
        })
        $keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $installed = @(Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } | ForEach-Object { "$($_.DisplayName)" } | Sort-Object -Unique)
        $review = @(Select-DownloadsToReview $files $installed $Settings.DownloadsOldDays)
        if (-not $review.Count) { Set-StepNote "nothing to look at in $folder"; return }

        $installers = @($review | Where-Object Kind -eq 'installer')
        $old = @($review | Where-Object Kind -eq 'old')
        if ($installers.Count) {
            Write-Host "Installers of apps that are installed now (in $folder):"
            $installers | ForEach-Object { Write-Host ("  {0,-50} {1,9}  {2}" -f $_.Name, (Format-Size $_.Bytes), $_.App) }
        }
        if ($old.Count) {
            Write-Host "Files of 100 MB or more not changed in $($Settings.DownloadsOldDays) days:"
            $old | ForEach-Object { Write-Host ("  {0,-50} {1,9}  {2}" -f $_.Name, (Format-Size $_.Bytes), $_.Date.ToString('yyyy-MM-dd')) }
        }
        $parts = @()
        if ($installers.Count) { $parts += "$($installers.Count) installer(s) of installed apps, $(Format-Size ($installers | Measure-Object Bytes -Sum).Sum)" }
        if ($old.Count) { $parts += "$($old.Count) big old file(s), $(Format-Size ($old | Measure-Object Bytes -Sum).Sum)" }
        Set-StepNote ($parts -join '; ')
    }
}
